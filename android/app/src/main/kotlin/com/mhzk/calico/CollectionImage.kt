package com.mhzk.calico

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream

internal object CollectionImage {
    fun read(resolver: ContentResolver, uri: Uri): ByteArray {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, bounds) }
        require(bounds.outWidth > 0 && bounds.outHeight > 0)
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 4096 ||
            bounds.outWidth.toLong() * bounds.outHeight / sample / sample > 8_000_000) sample *= 2
        val bitmap = resolver.openInputStream(uri)!!.use {
            BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
        } ?: error("Unsupported image")
        val orientation = runCatching { resolver.openInputStream(uri)!!.use {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)
        } }.getOrDefault(1)
        val matrix = Matrix().apply {
            if (orientation in listOf(3, 4)) setRotate(180f)
            if (orientation in listOf(5, 6)) setRotate(90f)
            if (orientation in listOf(7, 8)) setRotate(-90f)
            if (orientation in listOf(2, 4, 5, 7)) postScale(-1f, 1f)
        }
        val oriented = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        if (oriented !== bitmap) bitmap.recycle()
        return try { encode(oriented, 100_000, 1600) }
        finally { oriented.recycle() }
    }

    fun artwork(data: ByteArray): ByteArray {
        require(data.size <= 2 * 1024 * 1024)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        require(bounds.outWidth in 1..16384 && bounds.outHeight in 1..16384)
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 640) sample *= 2
        val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size,
            BitmapFactory.Options().apply { inSampleSize = sample }) ?: error("Unsupported artwork")
        return try { encode(bitmap, 45_000, 360) }
        finally { bitmap.recycle() }
    }

    @Suppress("DEPRECATION")
    private fun encode(source: Bitmap, target: Int, detailFloor: Int): ByteArray {
        val lossy = if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSY
            else Bitmap.CompressFormat.WEBP
        val lossless = if (Build.VERSION.SDK_INT >= 30) Bitmap.CompressFormat.WEBP_LOSSLESS
            else Bitmap.CompressFormat.WEBP

        fun compress(bitmap: Bitmap, format: Bitmap.CompressFormat, quality: Int) =
            ByteArrayOutputStream().use {
                check(bitmap.compress(format, quality, it))
                it.toByteArray()
            }

        val exact = compress(source, lossless, 100)
        if (exact.size <= target) return exact
        val sharp = compress(source, lossy, 84)
        if (sharp.size <= target) return sharp
        val smallerFile = compress(source, lossy, 76)
        if (smallerFile.size <= target) return smallerFile

        val shorterEdge = minOf(source.width, source.height)
        val floor = maxOf(0.65f, detailFloor.toFloat() / shorterEdge)
        for (scale in listOf(.86f, .74f, .65f)) {
            if (scale < floor) break
            val resized = Bitmap.createScaledBitmap(source, (source.width * scale).toInt(),
                (source.height * scale).toInt(), true)
            try {
                val candidate = compress(resized, lossy, 82)
                if (candidate.size <= target) return candidate
            } finally {
                if (resized !== source) resized.recycle()
            }
        }
        return if (sharp.size <= exact.size) sharp else exact
    }
}
