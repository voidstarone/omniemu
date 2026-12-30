package com.omniemu.android.stream

/**
 * Puts frames back together from their parts and hands them on in order. After a loss it waits for a key frame, as
 * nothing before one can be decoded right.
 */
class FrameAssembler(private val onFrame: (data: ByteArray, size: Int, number: Int) -> Unit) {
    private class Slot {
        var isUsed = false
        var number = 0
        var parts = 0
        var received = 0
        var isKeyFrame = false
        var lastSize = 0
        var data = ByteArray(0)
        var has = BooleanArray(0)
        val isWhole get() = isUsed && received == parts

        fun begin(packet: Packet) {
            isUsed = true
            number = packet.number
            parts = packet.parts
            isKeyFrame = packet.isKeyFrame
            received = 0
            lastSize = 0
            if (data.size < parts * Packet.PAYLOAD) data = ByteArray(parts * Packet.PAYLOAD)
            has = BooleanArray(parts)
        }
    }

    private val slots = List(SLOTS) { Slot() }
    private var next = 0
    var needsKeyFrame = true
        private set
    var delivered = 0
        private set
    var lost = 0
        private set

    fun reset() {
        slots.forEach { it.isUsed = false }
        next = 0
        delivered = 0
        lost = 0
        needsKeyFrame = true
    }

    /** What was decoded so far is gone. */
    fun waitForKeyFrame() { needsKeyFrame = true }

    fun add(packet: Packet) {
        if (packet.parts !in 1..MOST_PARTS || packet.part >= packet.parts || packet.size == 0) return
        val isLast = packet.part + 1 == packet.parts
        if (!isLast && packet.size != Packet.PAYLOAD) return
        if (delivered > 0 && isOlder(packet.number, next)) return

        val slot = slotOf(packet.number)
        if (!slot.isUsed || slot.number != packet.number) {
            if (slot.isUsed && isOlder(packet.number, slot.number)) return
            // Its frame is four behind and will not get here any more.
            if (slot.isUsed && delivered > 0 && !isOlder(slot.number, next)) needsKeyFrame = true
            slot.begin(packet)
        }
        if (packet.parts != slot.parts || slot.has[packet.part]) return
        slot.has[packet.part] = true
        slot.received++
        packet.data.copyInto(slot.data, packet.part * Packet.PAYLOAD, packet.offset, packet.offset + packet.size)
        if (isLast) slot.lastSize = packet.size
        if (slot.isWhole) arrived(slot)
    }

    private fun arrived(slot: Slot) {
        if (slot.number == next && !needsKeyFrame) {
            handOn(slot)
        } else {
            if (slot.isKeyFrame) {
                if (delivered > 0) lost += slot.number - next
                needsKeyFrame = false
                handOn(slot)
            } else if (!needsKeyFrame && !isOlder(slot.number, next + 2)) {
                // One frame may overtake another, but not two.
                needsKeyFrame = true
            }
            if (needsKeyFrame) return
        }
        while (true) {
            val following = slotOf(next)
            if (!following.isWhole || following.number != next || needsKeyFrame) return
            handOn(following)
        }
    }

    private fun handOn(slot: Slot) {
        delivered++
        next = slot.number + 1
        slot.isUsed = false
        onFrame(slot.data, (slot.parts - 1) * Packet.PAYLOAD + slot.lastSize, slot.number)
    }

    private fun slotOf(number: Int) = slots[Integer.remainderUnsigned(number, SLOTS)]

    private companion object {
        const val SLOTS = 4
        const val MOST_PARTS = 2048
        fun isOlder(a: Int, b: Int) = a - b < 0
    }
}
