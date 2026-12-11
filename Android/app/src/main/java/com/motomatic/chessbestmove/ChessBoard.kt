package com.motomatic.chessbestmove

import android.graphics.Paint
import android.graphics.Rect
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

internal val LightSquare = Color(0xFFEEEED2)
internal val DarkSquare = Color(0xFF769656)
internal val Paper = Color(0xFFF1EEE5)
internal val BoardInk = Color(0xFF17150F)
internal val ArrowBlue = Color(0xFF2047D8)

internal data class MoveMotion(val from: Int, val to: Int, val progress: Float)

@Composable
internal fun ChessBoard(
    fen: Fen,
    whiteAtBottom: Boolean,
    modifier: Modifier = Modifier,
    flagged: Set<Int> = emptySet(),
    from: Int? = null,
    to: Int? = null,
    motion: MoveMotion? = null,
    onSquare: ((Int) -> Unit)? = null,
) {
    val context = LocalContext.current
    val typeface = remember(context) { context.resources.getFont(R.font.chess_pieces) }
    val piecePaint = remember(typeface) {
        Paint(Paint.ANTI_ALIAS_FLAG).apply { this.typeface = typeface; textAlign = Paint.Align.LEFT }
    }
    val boardLabel = stringResource(R.string.chessboard)
    val shape = RoundedCornerShape(8.dp)
    BoxWithConstraints(
        modifier.fillMaxWidth().aspectRatio(1f).clip(shape)
            .border(1.dp, BoardInk.copy(alpha = .25f), shape)
            .then(if (onSquare == null) Modifier.semantics { contentDescription = boardLabel } else Modifier),
    ) {
        val tile = maxWidth / 8
        Canvas(Modifier.fillMaxSize()) {
            val step = size.width / 8f
            fun center(square: Int): Offset {
                val file = square % 8
                val rank = square / 8
                val x = if (whiteAtBottom) file else 7 - file
                val y = if (whiteAtBottom) 7 - rank else rank
                return Offset((x + .5f) * step, (y + .5f) * step)
            }

            for (row in 0 until 8) {
                for (column in 0 until 8) {
                    val square = indexAt(row, column, whiteAtBottom)
                    val start = Offset(column * step, row * step)
                    val color = if ((row + column) % 2 == 0) LightSquare else DarkSquare
                    drawRect(if (square in flagged) Color(0xFFF7CB73) else color,
                        topLeft = start, size = androidx.compose.ui.geometry.Size(step + .5f, step + .5f))
                }
            }

            drawIntoCanvas { drawing ->
                val canvas = drawing.nativeCanvas
                val reusableBounds = Rect()
                fun piece(letter: Char, at: Offset) {
                    val solid = chessGlyph(letter.lowercaseChar())
                    val outline = chessGlyph(letter)
                    val reference = if (letter.isUpperCase()) outline else solid
                    piecePaint.textSize = step
                    piecePaint.getTextBounds(reference, 0, reference.length, reusableBounds)
                    val largest = maxOf(reusableBounds.width(), reusableBounds.height())
                    if (largest == 0) return
                    piecePaint.textSize = step * (step * .78f / largest)
                    piecePaint.getTextBounds(reference, 0, reference.length, reusableBounds)
                    val x = at.x - reusableBounds.exactCenterX()
                    val y = at.y - reusableBounds.exactCenterY()
                    if (letter.isUpperCase()) {
                        piecePaint.color = Color(0xFFFFFCF1).toArgb()
                        canvas.drawText(solid, x, y, piecePaint)
                    }
                    piecePaint.color = BoardInk.toArgb()
                    canvas.drawText(reference, x, y, piecePaint)
                }

                for (square in fen.pieces.indices) {
                    val letter = fen.pieces[square] ?: continue
                    if (motion?.from != square) piece(letter, center(square))
                }
                if (motion != null) {
                    val start = center(motion.from)
                    val end = center(motion.to)
                    fen.pieces[motion.from]?.let { piece(it, start + (end - start) * motion.progress) }
                }
            }

            if (from != null && to != null) {
                val start = center(from)
                val end = center(to)
                val direction = end - start
                val length = direction.getDistance()
                if (length > 0f) {
                    val unit = direction / length
                    val angle = kotlin.math.atan2(direction.y, direction.x)
                    val head = .38f * step
                    val shaftEnd = end - unit * (.22f * step)
                    drawLine(Color.White, start + unit * (.16f * step), shaftEnd, step * .19f)
                    drawLine(ArrowBlue, start + unit * (.16f * step), shaftEnd, step * .13f)
                    val triangle = Path().apply {
                        moveTo(end.x, end.y)
                        lineTo(end.x - head * cos(angle - PI.toFloat() / 6),
                            end.y - head * sin(angle - PI.toFloat() / 6))
                        lineTo(end.x - head * cos(angle + PI.toFloat() / 6),
                            end.y - head * sin(angle + PI.toFloat() / 6))
                        close()
                    }
                    drawPath(triangle, ArrowBlue)
                }
            }
        }

        if (onSquare != null) {
            Column {
                repeat(8) { row ->
                    Row {
                        repeat(8) { column ->
                            val square = indexAt(row, column, whiteAtBottom)
                            val piece = fen.pieces[square]
                            val label = if (piece == null) stringResource(R.string.empty_square, squareName(square))
                                else stringResource(R.string.occupied_square, squareName(square), spokenPiece(piece))
                            Box(Modifier.size(tile).background(Color.Transparent)
                                .clickable(role = Role.Button) { onSquare(square) }
                                .semantics { contentDescription = label })
                        }
                    }
                }
            }
        }
    }
}

internal fun chessGlyph(piece: Char): String {
    val offset = "kqrbnp".indexOf(piece.lowercaseChar())
    if (offset < 0) return ""
    return ((if (piece.isUpperCase()) 0x2654 else 0x265A) + offset).toChar().toString()
}

@Composable
internal fun pieceKind(piece: Char): String = stringResource(
    when (piece.lowercaseChar()) {
        'n' -> R.string.knight
        'b' -> R.string.bishop
        'r' -> R.string.rook
        'q' -> R.string.queen
        'k' -> R.string.king
        else -> R.string.pawn
    }
)

@Composable
internal fun spokenPiece(piece: Char): String = stringResource(
    if (piece.isUpperCase()) R.string.white_piece else R.string.black_piece, pieceKind(piece)
)

private fun indexAt(row: Int, column: Int, whiteAtBottom: Boolean): Int =
    if (whiteAtBottom) (7 - row) * 8 + column else row * 8 + (7 - column)
