package com.omniemu.android.stream

import android.util.Log
import android.view.Surface
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketAddress
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

sealed interface StreamState {
    data object Waiting : StreamState

    /** @property isSilent nothing comes from the Mac at the moment */
    data class Playing(val format: VideoFormat, val isSilent: Boolean = false) : StreamState
    data object Failed : StreamState
}

/** The game the Mac sends, as the screens see it. */
interface GameStream {
    val state: StateFlow<StreamState>

    /** Held by the user's menu, or while the app is not in front. */
    var isPaused: Boolean

    /** Sent to the Mac while it is set. */
    var gun: TouchGun?

    fun start()
    fun stop()

    /** Null before the surface goes; nothing draws on it once this returns. */
    fun showOn(surface: Surface?)

    /** Tells the Mac, and waits for the next game. */
    fun quitGame()
}

/** Receives the game on a thread of its own, and tells the Mac how that goes. */
class StreamReceiver(
    private val decoders: VideoDecoderFactory,
    private val speaker: Speaker,
    private val camera: GameCamera,
    private val pads: PadReports,
    private val motors: PadShaking,
) : GameStream {
    private class Session(val id: Int, val mac: SocketAddress, val address: InetAddress, val format: VideoFormat)

    override val state = MutableStateFlow<StreamState>(StreamState.Waiting)

    @Volatile
    override var isPaused = false

    @Volatile
    override var gun: TouchGun? = null

    @Volatile
    private var isRunning = false

    @Volatile
    private var quits = false
    private var receiver: Thread? = null

    /** Guards the surface and the decoder on it. */
    private val screen = Any()
    private var surface: Surface? = null
    private var decoder: VideoDecoder? = null

    // The rest belongs to the thread.
    private val sound = SoundBuffer()
    private val frames = FrameAssembler(::show)
    private var session: Session? = null
    private var endedSession: Int? = null
    private var toldPause = false
    private var lastPacket = 0L
    private var lastStatus = 0L
    private var lastGun = 0L
    private var gunNumber = 0
    private var lastPads = 0L
    private var padNumber = 0

    /** When the Mac last told of the motors; null for not at all. */
    private var lastShakes: Long? = null
    private var isLooking = false
    private var cameraWanted = 0L
    private var imageNumber = 0

    override fun start() {
        if (receiver != null) return
        isRunning = true
        receiver = thread(name = "Stream", priority = Thread.MAX_PRIORITY) {
            try {
                DatagramSocket(null).use { socket ->
                    socket.reuseAddress = true
                    socket.receiveBufferSize = RECEIVE_BUFFER
                    socket.soTimeout = WAIT_MS
                    socket.bind(InetSocketAddress(Packet.PORT))
                    run(socket)
                }
            } catch (e: IOException) {
                Log.e(TAG, "Cannot receive games", e)
                state.value = StreamState.Failed
            }
        }
    }

    override fun stop() {
        isRunning = false
        receiver?.join()
        receiver = null
    }

    override fun quitGame() { quits = true }

    override fun showOn(surface: Surface?) = synchronized(screen) {
        closeDecoder()
        this.surface = surface
    }

    private fun run(socket: DatagramSocket) {
        val datagram = DatagramPacket(ByteArray(Packet.HEADER + Packet.PAYLOAD + 1), Packet.HEADER + Packet.PAYLOAD + 1)
        while (isRunning) {
            sendGun(socket)
            sendPads(socket)
            sendCamera(socket)
            // Nobody is left to end it.
            lastShakes?.let { if (now() - it > SHAKES_FOR_MS) restPads() }
            if (quits) {
                quits = false
                endGame(socket)
            }
            try {
                datagram.length = datagram.data.size
                socket.receive(datagram)
                Packet.read(datagram.data, datagram.length)?.let { receive(it, datagram) }
            } catch (_: SocketTimeoutException) {
                // Then there is time for the rest.
            }
            session?.let { keepUp(socket, it) }
        }
        endGame(socket)
    }

    private fun receive(packet: Packet, from: DatagramPacket) {
        if (packet.type == Packet.HELLO) begin(packet, from)
        val session = session ?: return
        if (packet.session != session.id || from.address != session.address) return
        lastPacket = now()
        when (packet.type) {
            Packet.VIDEO -> frames.add(packet)
            Packet.SOUND -> sound.write(packet)
            Packet.BYE -> forgetGame()
            Packet.CAMERA_WANTED -> look()
            Packet.PAD_SHAKES -> shake(packet)
        }
    }

    private fun begin(hello: Packet, from: DatagramPacket) {
        // It may not have heard yet that its game was left.
        if (hello.session == session?.id || hello.session == endedSession) return
        val format = VideoFormat.read(hello) ?: return
        synchronized(screen) { closeDecoder() }
        session = Session(hello.session, from.socketAddress, from.address, format)
        frames.reset()
        sound.clear()
        speaker.start(sound)
        lastStatus = 0
        state.value = StreamState.Playing(format)
    }

    /** What has to happen every now and then. */
    private fun keepUp(socket: DatagramSocket, session: Session) {
        val now = now()
        val silentFor = now - lastPacket
        val playing = state.value as? StreamState.Playing ?: return
        if (silentFor > GIVE_UP_AFTER_MS) return endGame(socket)
        val isSilent = silentFor > SILENT_AFTER_MS
        if (playing.isSilent != isSilent) state.value = playing.copy(isSilent = isSilent)
        // Without a surface the Mac need not send anything. A game that waits still has to be told so.
        if (!openDecoder(session) && !isPaused) return
        val interval = if (frames.needsKeyFrame) KEY_REQUEST_EVERY_MS else STATUS_EVERY_MS
        if (now - lastStatus >= interval || toldPause != isPaused || isAnswerDue) sendStatus(socket, session)
    }

    // MARK: - The picture

    /** The number of the frame shown last, which the Mac times the answer to. */
    private var lastFrame = 0
    private var isAnswerDue = false

    /** True when there is one. */
    private fun openDecoder(session: Session): Boolean = synchronized(screen) {
        if (decoder != null) return true
        val surface = surface ?: return false
        try {
            decoder = decoders.open(session.format, surface)
            frames.waitForKeyFrame()
            true
        } catch (e: IOException) {
            fail(e)
        } catch (e: IllegalStateException) {
            fail(e)
        } catch (e: IllegalArgumentException) {
            fail(e)
        }
    }

    private fun show(data: ByteArray, size: Int, number: Int) {
        synchronized(screen) {
            try {
                if (decoder?.submit(data, size) != true) frames.waitForKeyFrame()
            } catch (e: IllegalStateException) {
                fail(e)
            }
        }
        lastFrame = number
        if (Integer.remainderUnsigned(number, STATUS_EVERY_FRAMES) == 0) isAnswerDue = true
    }

    private fun closeDecoder() {
        decoder?.close()
        decoder = null
    }

    private fun fail(e: Exception): Boolean {
        Log.e(TAG, "Cannot show the game", e)
        closeDecoder()
        state.value = StreamState.Failed
        quits = true
        return false
    }

    // MARK: - To the Mac

    private fun send(socket: DatagramSocket, session: Session, type: Int, number: Int, payload: ByteArray = ByteArray(0)) =
        send(socket, session, Packet(session.id, type, number = number, data = payload))

    private fun send(socket: DatagramSocket, session: Session, packet: Packet) {
        val bytes = packet.bytes()
        try {
            socket.send(DatagramPacket(bytes, bytes.size, session.mac))
        } catch (e: IOException) {
            Log.w(TAG, "The Mac cannot be reached", e) // the next one may get there
        }
    }

    private fun sendStatus(socket: DatagramSocket, session: Session) {
        val (hasDecoder, queued) = synchronized(screen) { (decoder != null) to (decoder?.queued ?: -1) }
        toldPause = isPaused
        val payload = ByteBuffer.allocate(STATUS_SIZE).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(frames.delivered).putInt(frames.lost).putShort(queued.toShort())
            .putShort((sound.waiting * 1000 / SoundBuffer.RATE).toShort())
            .put(if (hasDecoder && frames.needsKeyFrame) 1 else 0).put(if (toldPause) 1 else 0)
            .put(if (camera.isThere) 1 else 0)
        send(socket, session, Packet.STATUS, lastFrame, payload.array())
        lastStatus = now()
        isAnswerDue = false
    }

    /** The whole state every time, so that the next packet makes up for a lost one. */
    private fun sendGun(socket: DatagramSocket) {
        val gun = gun ?: return
        val session = session ?: return
        while (true) sendGun(socket, session, gun.nextPress() ?: break)
        if (now() - lastGun >= GUN_EVERY_MS) sendGun(socket, session, gun.report())
    }

    private fun sendGun(socket: DatagramSocket, session: Session, report: ByteArray) {
        send(socket, session, Packet.GUN, ++gunNumber, byteArrayOf(FIRST_PLAYER) + report)
        lastGun = now()
    }

    /** As with the gun. */
    private fun sendPads(socket: DatagramSocket) {
        val session = session ?: return
        while (true) send(socket, session, Packet.PAD, ++padNumber, pads.nextChange() ?: break)
        if (now() - lastPads < PADS_EVERY_MS) return
        lastPads = now()
        for (report in pads.all()) send(socket, session, Packet.PAD, ++padNumber, report)
    }

    private fun shake(packet: Packet) {
        lastShakes = now()
        motors.shake(List(packet.size) { packet.data[packet.offset + it].toInt() and 0xFF })
    }

    private fun restPads() {
        lastShakes = null
        motors.rest()
    }

    private fun look() {
        cameraWanted = now()
        if (!isLooking) camera.start()
        isLooking = true
    }

    private fun lookAway() {
        if (isLooking) camera.stop()
        isLooking = false
    }

    private fun sendCamera(socket: DatagramSocket) {
        if (!isLooking) return
        // The Mac keeps saying so while its game looks.
        if (now() - cameraWanted > CAMERA_WANTED_FOR_MS) return lookAway()
        val session = session ?: return
        val image = camera.takeImage() ?: return
        for (packet in Packet.camera(image, ++imageNumber, session.id)) send(socket, session, packet)
    }

    private fun endGame(socket: DatagramSocket) {
        val session = session ?: return
        // One may get lost.
        repeat(3) { send(socket, session, Packet.QUIT, lastFrame) }
        forgetGame()
    }

    private fun forgetGame() {
        endedSession = session?.id
        session = null
        synchronized(screen) { closeDecoder() }
        speaker.stop()
        lookAway()
        restPads()
        // A failure stays until the next game.
        if (state.value is StreamState.Playing) state.value = StreamState.Waiting
    }

    private fun now() = System.nanoTime() / 1_000_000

    private companion object {
        const val TAG = "OmniEmu"
        const val WAIT_MS = 4
        const val RECEIVE_BUFFER = 4 shl 20
        const val STATUS_SIZE = 16
        const val STATUS_EVERY_FRAMES = 15
        const val STATUS_EVERY_MS = 250L
        const val KEY_REQUEST_EVERY_MS = 40L
        const val SILENT_AFTER_MS = 2_000L
        const val GIVE_UP_AFTER_MS = 15_000L
        const val GUN_EVERY_MS = 8L
        const val PADS_EVERY_MS = 50L
        const val CAMERA_WANTED_FOR_MS = 1_500L
        const val SHAKES_FOR_MS = 1_000L
        const val FIRST_PLAYER: Byte = 1
    }
}
