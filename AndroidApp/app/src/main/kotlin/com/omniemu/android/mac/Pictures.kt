package com.omniemu.android.mac

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import com.omniemu.android.box.BoxShape
import com.omniemu.android.box.BoxSide
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

class BoxPictures(val shape: BoxShape, val sides: Map<BoxSide, Bitmap>)

/** The pictures the Mac draws, by their paths. */
interface Pictures {
    /** The one that is here already. */
    fun cached(path: String): Bitmap?
    suspend fun load(path: String): Bitmap?

    /** Null if the game has no box. */
    suspend fun box(token: String, height: Int, scale: Float): BoxPictures?

    /** They may have changed on the Mac. */
    fun forget()
}

class MacPictures(private val connection: () -> MacConnection?, private val decoding: CoroutineContext) : Pictures {
    private val cache = object : LruCache<String, Bitmap>((Runtime.getRuntime().maxMemory() / 4).toInt()) {
        override fun sizeOf(key: String, value: Bitmap) = value.byteCount
    }
    private val requests = Semaphore(AT_ONCE)

    override fun cached(path: String): Bitmap? = cache.get(path)
    override fun forget() = cache.evictAll()

    override suspend fun load(path: String): Bitmap? {
        cached(path)?.let { return it }
        val answer = requests.withPermit { connection()?.get(path) } ?: return null
        if (!answer.isOK) return null
        val picture = withContext(decoding) { BitmapFactory.decodeByteArray(answer.body, 0, answer.body.size) }
        return picture?.also { cache.put(path, it) }
    }

    override suspend fun box(token: String, height: Int, scale: Float): BoxPictures? = coroutineScope {
        val answer = connection()?.get("/box/$token")?.takeIf { it.isOK } ?: return@coroutineScope null
        val shape = BoxShape.parse(answer.text) ?: return@coroutineScope null
        val sides = BoxSide.entries.filter { it != BoxSide.CORNER || shape.cornerRadius > 0 }
        val pictures = sides.map { async { load("/box/$token/${it.path}?height=$height&scale=$scale") } }.awaitAll()
        // One with a side missing would have a hole.
        if (pictures.any { it == null }) null else BoxPictures(shape, sides.zip(pictures.filterNotNull()).toMap())
    }

    private companion object {
        const val AT_ONCE = 4
    }
}
