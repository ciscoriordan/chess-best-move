package com.motomatic.chessbestmove

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.net.Uri
import android.os.Build
import android.util.AtomicFile
import androidx.exifinterface.media.ExifInterface
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.nio.FloatBuffer
import java.security.MessageDigest

internal object NativeBridge {
    init { System.loadLibrary("chessjni") }

    @JvmStatic external fun recognize(data: ByteArray, width: Int, height: Int, classifier: PieceModel): String
    @JvmStatic external fun position(fen: String): String
    @JvmStatic external fun search(networkDirectory: String, fen: String, milliseconds: Int, varied: Boolean): String
    @JvmStatic external fun move(fen: String, uci: String): String
}

internal class PieceModel(context: Context) : AutoCloseable {
    private val environment = OrtEnvironment.getEnvironment()
    private val session = OrtSession.SessionOptions().use { options ->
        options.setIntraOpNumThreads(2)
        options.setInterOpNumThreads(1)
        environment.createSession(context.assets.open("PieceClassifier.onnx").use { it.readBytes() }, options)
    }

    // Called synchronously by the shared Swift recognizer through JNI.
    fun classify(crops: FloatArray): FloatArray {
        val shape = longArrayOf(64, 3, 64, 64)
        OnnxTensor.createTensor(environment, FloatBuffer.wrap(crops), shape).use { tensor ->
            session.run(mapOf("squares" to tensor)).use { outputs ->
                val result = FloatArray(64 * 14)
                var offset = 0
                for (name in listOf("logits", "highlight")) {
                    val rows = outputs.get(name).get().value as Array<*>
                    for (row in rows) {
                        val values = row as FloatArray
                        values.copyInto(result, offset)
                        offset += values.size
                    }
                }
                check(offset == result.size)
                return result
            }
        }
    }

    override fun close() = session.close()
}

internal class AnalysisProblem(val code: String) : Exception(code)

internal data class ImportedBoard(
    val fen: String,
    val whiteAtBottom: Boolean,
    val doubts: List<String>,
    val uncertain: Set<Int>,
    val fingerprint: String?,
    val inferredCastling: Boolean,
)

internal data class MoveAnswer(
    val fen: String,
    val move: JSONObject,
    val score: Int,
    val mate: Boolean,
    val depth: Int,
    val whiteAtBottom: Boolean,
    val fingerprints: List<String>,
    val timestamp: Long,
    val inferredCastling: Boolean,
    val thinkTime: Int,
    val varied: Boolean,
) {
    val san: String get() = move.getString("san")
    val to: Int get() = move.getInt("to")
    val from: Int get() = move.getInt("from")

    fun encode(): JSONObject = JSONObject()
        .put("fen", fen).put("move", move).put("score", score).put("mate", mate)
        .put("depth", depth).put("whiteAtBottom", whiteAtBottom)
        .put("fingerprints", JSONArray(fingerprints)).put("timestamp", timestamp)
        .put("inferredCastling", inferredCastling).put("thinkTime", thinkTime).put("varied", varied)

    companion object {
        fun decode(json: JSONObject) = MoveAnswer(
            json.getString("fen"), json.getJSONObject("move"), json.getInt("score"),
            json.getBoolean("mate"), json.getInt("depth"), json.getBoolean("whiteAtBottom"),
            json.optJSONArray("fingerprints").strings(), json.getLong("timestamp"),
            json.optBoolean("inferredCastling"), json.optInt("thinkTime", 1000), json.optBoolean("varied"),
        )
    }
}

internal class HistoryStore(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "analysis-history.json"))

    @Synchronized fun read(): List<MoveAnswer> {
        val data = try {
            file.readFully()
        } catch (_: FileNotFoundException) {
            return emptyList()
        }
        val array = JSONArray(data.decodeToString())
        return (0 until array.length()).map { MoveAnswer.decode(array.getJSONObject(it)) }
    }

    @Synchronized fun replace(answers: List<MoveAnswer>) {
        val output = file.startWrite()
        try {
            val data = JSONArray(answers.take(500).map(MoveAnswer::encode)).toString()
            output.write(data.encodeToByteArray())
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
    }

    @Synchronized fun remember(answer: MoveAnswer): List<MoveAnswer> {
        val stored = read()
        val previous = stored.firstOrNull {
            samePositionAndMode(it, answer)
        }
        val fingerprints = (answer.fingerprints + previous?.fingerprints.orEmpty()).distinct().take(8)
        val retained = listOf(answer.copy(fingerprints = fingerprints)) + stored.filter {
            !samePositionAndMode(it, answer)
        }
        val results = retained.take(500)
        replace(results)
        return results
    }

    private fun samePositionAndMode(first: MoveAnswer, second: MoveAnswer): Boolean =
        first.varied == second.varied && positionIdentity(first.fen) == positionIdentity(second.fen)
}

internal class AndroidAnalyzer(private val context: Context) : AutoCloseable {
    private var model: PieceModel? = null

    data class Pixels(val width: Int, val height: Int, val rgba: ByteArray) {
        val fingerprint: String by lazy {
            val hash = MessageDigest.getInstance("SHA-256")
            hash.update(ByteBuffer.allocate(8).putInt(width).putInt(height).array())
            hash.update(rgba)
            hash.digest().joinToString("") { "%02x".format(it) }
        }
    }

    fun decode(uri: Uri): Pixels {
        val bitmap = try {
            if (Build.VERSION.SDK_INT >= 28) {
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
                    val largerSide = maxOf(info.size.width, info.size.height)
                    if (largerSide > MAX_SIDE) {
                        decoder.setTargetSize((info.size.width.toLong() * MAX_SIDE / largerSide).toInt().coerceAtLeast(1),
                            (info.size.height.toLong() * MAX_SIDE / largerSide).toInt().coerceAtLeast(1))
                    }
                }
            } else {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
                if (options.outWidth <= 0 || options.outHeight <= 0) throw AnalysisProblem("invalidImage")
                options.inJustDecodeBounds = false
                options.inPreferredConfig = Bitmap.Config.ARGB_8888
                options.inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
                while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > MAX_SIDE) {
                    options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
                }
                context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
                    ?.let { applyExifOrientation(it, uri) }
            }
        } catch (_: Exception) {
            null
        } ?: throw AnalysisProblem("invalidImage")
        try {
            val width = bitmap.width
            val height = bitmap.height
            if (width !in 1..MAX_SIDE || height !in 1..MAX_SIDE) throw AnalysisProblem("invalidImage")
            val rgba = ByteArray(width * height * 4)
            val row = IntArray(width)
            for (y in 0 until height) {
                bitmap.getPixels(row, 0, width, 0, y, width, 1)
                for (x in row.indices) {
                    val pixel = row[x]
                    val offset = (y * width + x) * 4
                    val alpha = pixel ushr 24
                    rgba[offset] = (((pixel ushr 16) and 255) * alpha / 255).toByte()
                    rgba[offset + 1] = (((pixel ushr 8) and 255) * alpha / 255).toByte()
                    rgba[offset + 2] = ((pixel and 255) * alpha / 255).toByte()
                    rgba[offset + 3] = alpha.toByte()
                }
            }
            return Pixels(width, height, rgba)
        } finally {
            bitmap.recycle()
        }
    }

    // ImageDecoder applies EXIF automatically. BitmapFactory on API 26 and 27 does not.
    private fun applyExifOrientation(bitmap: Bitmap, uri: Uri): Bitmap {
        val orientation = runCatching {
            context.contentResolver.openInputStream(uri)?.use {
                ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            }
        }.getOrNull()
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
            else -> return bitmap
        }
        return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, false).also {
            if (it !== bitmap) bitmap.recycle()
        }
    }

    fun recognize(pixels: Pixels): ImportedBoard {
        val classifier = model ?: PieceModel(context).also { model = it }
        val output = try {
            JSONObject(NativeBridge.recognize(pixels.rgba, pixels.width, pixels.height, classifier)).verified()
        } catch (error: AnalysisProblem) {
            throw error
        } catch (_: Exception) {
            throw AnalysisProblem("classifier")
        }
        val uncertain = output.getJSONArray("uncertainSquares")
        val fen = output.getString("fen")
        return ImportedBoard(fen, output.getBoolean("whiteAtBottom"), output.getJSONArray("doubts").strings(),
            (0 until uncertain.length()).map { uncertain.getInt(it) }.toSet(), pixels.fingerprint,
            Fen.parse(fen).castling != "-")
    }

    fun validate(fen: String): JSONObject = JSONObject(NativeBridge.position(fen)).verified()

    fun search(board: ImportedBoard, milliseconds: Int, varied: Boolean): MoveAnswer {
        val fen = board.fen
        val search = JSONObject(NativeBridge.search(networkDirectory().absolutePath, fen, milliseconds, varied)).verified()
        val move = JSONObject(NativeBridge.move(fen, search.getString("uci"))).verified()
        return MoveAnswer(fen, move, search.getInt("score"), search.getBoolean("mate"), search.getInt("depth"),
            board.whiteAtBottom, listOfNotNull(board.fingerprint), System.currentTimeMillis(),
            board.inferredCastling, milliseconds, varied)
    }

    private fun networkDirectory(): File {
        val directory = File(context.noBackupFilesDir, "nnue")
        val name = context.assets.list("nnue").orEmpty().singleOrNull { it.endsWith(".nnue") }
            ?: throw AnalysisProblem("engineUnavailable")
        val file = AtomicFile(File(directory, name))
        directory.mkdirs()
        if (!file.baseFile.isFile) {
            val output = file.startWrite()
            try {
                context.assets.open("nnue/$name").use { input -> input.copyTo(output) }
                file.finishWrite(output)
            } catch (error: Exception) {
                file.failWrite(output)
                throw error
            }
        }
        return directory
    }

    override fun close() { model?.close() }

    private companion object {
        const val MAX_SIDE = 4096
    }
}

internal fun JSONObject.verified(): JSONObject {
    if (has("error")) throw AnalysisProblem(getString("error"))
    return this
}

internal fun JSONArray?.strings(): List<String> =
    if (this == null) emptyList() else (0 until length()).map { getString(it) }

internal fun positionIdentity(fen: String): String = fen.trim().split(Regex("\\s+")).take(5).joinToString(" ")

internal data class Fen(
    val pieces: List<Char?>,
    val blackToMove: Boolean,
    val castling: String,
    val enPassant: String,
    val halfmove: String,
    val fullmove: String,
) {
    fun encode(): String {
        val board = (7 downTo 0).joinToString("/") { rank ->
            buildString {
                var empty = 0
                for (file in 0 until 8) {
                    val piece = pieces[rank * 8 + file]
                    if (piece == null) {
                        empty++
                    } else {
                        if (empty != 0) append(empty)
                        empty = 0
                        append(piece)
                    }
                }
                if (empty != 0) append(empty)
            }
        }
        return "$board ${if (blackToMove) "b" else "w"} ${castling.ifEmpty { "-" }} $enPassant $halfmove $fullmove"
    }

    fun replace(index: Int, piece: Char?): Fen =
        copy(pieces = pieces.toMutableList().apply { set(index, piece) }, enPassant = "-")

    companion object {
        const val START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        const val EMPTY = "8/8/8/8/8/8/8/8 w - - 0 1"
        private val tokens = Regex("\\s+")

        fun parse(value: String): Fen {
            val fields = value.trim().split(tokens)
            require(fields.size in 2..6 && fields[1] in listOf("w", "b"))
            val ranks = fields[0].split("/")
            require(ranks.size == 8)
            val board = ranks.asReversed().flatMap { rank ->
                rank.flatMap { letter ->
                    when (letter) {
                        in '1'..'8' -> List<Char?>(letter.digitToInt()) { null }
                        in "pnbrqkPNBRQK" -> listOf(letter)
                        else -> throw IllegalArgumentException("Invalid piece")
                    }
                }.also { require(it.size == 8) }
            }
            return Fen(board, fields[1] == "b", fields.getOrElse(2) { "-" },
                fields.getOrElse(3) { "-" }, fields.getOrElse(4) { "0" }, fields.getOrElse(5) { "1" })
        }
    }
}

internal fun squareName(index: Int): String = "${('a'.code + index % 8).toChar()}${1 + index / 8}"
