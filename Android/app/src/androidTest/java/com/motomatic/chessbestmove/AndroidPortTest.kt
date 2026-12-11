package com.motomatic.chessbestmove

import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer

@RunWith(AndroidJUnit4::class)
class AndroidPortTest {
    @Test fun threeNewPlacementsAreFreeAndReanalysisDoesNotSpendAgain() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext.createDeviceProtectedStorageContext()
        val preferences = context.getSharedPreferences("analysis-allowance", 0)
        check(preferences.edit().clear().commit())
        try {
            val allowance = AnalysisAllowance(context)
            val first = Fen.START
            val second = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
            val third = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
            val fourth = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
            val unused = checkNotNull(allowance.authorize(first, pro = false))
            assertTrue(unused.charge)
            assertEquals(3, allowance.remaining)
            for (fen in listOf(first, second, third)) allowance.commit(checkNotNull(allowance.authorize(fen, pro = false)))
            assertEquals(0, allowance.remaining)
            assertNull(allowance.authorize(fourth, pro = false))
            val restored = AnalysisAllowance(context)
            val sameBoard = Fen.parse(first).copy(blackToMove = true, castling = "-").encode()
            assertFalse(checkNotNull(restored.authorize(sameBoard, pro = false)).charge)
            val flipped = Fen.parse(first).run { copy(pieces = pieces.reversed()).encode() }
            assertFalse(checkNotNull(restored.authorize(flipped, pro = false)).charge)
            val proCredit = checkNotNull(restored.authorize(fourth, pro = true))
            assertFalse(proCredit.charge)
            restored.commit(proCredit)
            assertNotNull(AnalysisAllowance(context).authorize(fourth, pro = false))
        } finally {
            check(preferences.edit().clear().commit())
        }
    }

    @Test fun cameraJpegUsesExifOrientation() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val image = File.createTempFile("rotated-camera-", ".jpg", app.cacheDir)
        val bitmap = Bitmap.createBitmap(80, 40, Bitmap.Config.ARGB_8888)
        try {
            val colors = IntArray(80 * 40) { if (it % 80 < 40) Color.RED else Color.BLUE }
            bitmap.setPixels(colors, 0, 80, 0, 0, 80, 40)
            val jpeg = ByteArrayOutputStream().use { output ->
                assertTrue(bitmap.compress(Bitmap.CompressFormat.JPEG, 95, output))
                output.toByteArray()
            }
            // APP1 with one big-endian TIFF entry for orientation. This also works on
            // Android 8, where the platform cannot add EXIF to this JPEG itself.
            val exif = ByteBuffer.allocate(36)
                .putShort(0xffe1.toShort()).putShort(34)
                .put(byteArrayOf(69, 120, 105, 102, 0, 0))
                .putShort(0x4d4d).putShort(42).putInt(8)
                .putShort(1).putShort(0x0112).putShort(3).putInt(1)
                .putShort(ExifInterface.ORIENTATION_ROTATE_90.toShort()).putShort(0).putInt(0)
                .array()
            image.outputStream().use { output ->
                output.write(jpeg, 0, 2)
                output.write(exif)
                output.write(jpeg, 2, jpeg.size - 2)
            }
            val pixels = AndroidAnalyzer(app).use { it.decode(Uri.fromFile(image)) }
            assertEquals(40, pixels.width)
            assertEquals(80, pixels.height)
            fun channel(y: Int, channel: Int) = pixels.rgba[(y * pixels.width + 20) * 4 + channel].toInt() and 255
            assertTrue(channel(y = 20, channel = 0) > 220)
            assertTrue(channel(y = 60, channel = 2) > 220)
        } finally {
            bitmap.recycle()
            image.delete()
        }
    }

    @Test fun screenshotRecognitionAndOnDeviceSearch() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val app = instrumentation.targetContext
        val image = File.createTempFile("chess-fixture-", ".png", app.cacheDir)
        try {
            instrumentation.context.assets.open("synth_00011.png").use { source ->
                image.outputStream().use { target -> source.copyTo(target) }
            }
            AndroidAnalyzer(app).use { analyzer ->
                val pixels = analyzer.decode(Uri.fromFile(image))
                val board = analyzer.recognize(pixels)
                val expected = "4rk1r/p2n1p2/b1p2b2/qp1p2p1/PP1pPPN1/2P2P2/4N2P/R1B2QK1 b - -"
                assertEquals(expected, board.fen.split(' ').take(4).joinToString(" "))
                assertTrue(board.whiteAtBottom)
                assertEquals(pixels.fingerprint, board.fingerprint)

                for (varied in listOf(false, true)) {
                    val answer = analyzer.search(board, 1000, varied)
                    assertEquals(varied, answer.varied)
                    assertTrue(answer.depth > 0)
                    assertTrue(answer.san.isNotBlank())
                    assertNotNull(Fen.parse(answer.move.getString("fenAfter")))
                }
            }
        } finally {
            image.delete()
        }
    }

    @Test fun moveReadoutKeepsCastlingCapturesAndPromotions() {
        val castle = JSONObject(NativeBridge.move("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "e1c1")).verified()
        assertEquals("O-O-O", castle.getString("san"))
        assertEquals("queen", castle.getString("castle"))
        val capture = JSONObject(NativeBridge.move("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5d6")).verified()
        assertEquals("exd6", capture.getString("san"))
        assertTrue(capture.getBoolean("enPassant"))
        val promotion = JSONObject(NativeBridge.move("7k/P7/8/8/8/8/8/4K3 w - - 0 1", "a7a8q")).verified()
        assertEquals("a8=Q+", promotion.getString("san"))
        assertEquals("q", promotion.getString("promotion"))
    }
}
