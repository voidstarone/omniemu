package com.omniemu.android.ui

import android.graphics.Canvas
import android.graphics.LightingColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import com.omniemu.android.box.BoxQuad
import com.omniemu.android.mac.BoxPictures

/** Draws a box in perspective: each side is its picture, pulled to where its corners are seen. */
class BoxPainter {
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)
    private val matrix = Matrix()

    /** @param quads of the box, around [middle] */
    fun DrawScope.draw(box: BoxPictures, quads: List<BoxQuad>, middle: Offset) {
        drawIntoCanvas { canvas ->
            canvas.save()
            canvas.translate(middle.x, middle.y)
            for (quad in quads) draw(canvas.nativeCanvas, box, quad)
            canvas.restore()
        }
    }

    private fun draw(canvas: Canvas, box: BoxPictures, quad: BoxQuad) {
        val picture = box.sides[quad.side] ?: return
        val width = picture.width.toFloat()
        val height = picture.height.toFloat()
        if (!matrix.setPolyToPoly(floatArrayOf(0f, 0f, width, 0f, width, height, 0f, height), 0, quad.corners, 0, 4)) return
        val light = (255 * (1 - (1 - quad.brightness) * box.shape.shade)).toInt().coerceIn(0, 255)
        paint.colorFilter = LightingColorFilter(light shl 16 or (light shl 8) or light, 0)
        canvas.drawBitmap(picture, matrix, paint)
    }
}
