package com.motomatic.chessbestmove

import android.content.Context

/** Credit history is separate from the deletable results list. */
internal class AnalysisAllowance(context: Context) {
    private val preferences = context.getSharedPreferences("analysis-allowance", Context.MODE_PRIVATE)
    private var spent = preferences.getInt("spent", 0).coerceIn(0, FREE_ANALYSES)
    private var recognized = preferences.getString("placements", "").orEmpty()
        .split(',').filter(String::isNotEmpty)

    val remaining: Int get() = FREE_ANALYSES - spent

    fun authorize(fen: String, pro: Boolean): Credit? {
        val squares = Fen.parse(fen).pieces.joinToString("") { it?.toString() ?: "." }
        val placement = minOf(squares, squares.reversed())
        return when {
            placement in recognized -> Credit(placement, charge = false, remember = false)
            pro -> Credit(placement, charge = false, remember = true)
            remaining > 0 -> Credit(placement, charge = true, remember = true)
            else -> null
        }
    }

    fun commit(credit: Credit) {
        if (!credit.remember || credit.placement in recognized) return
        val nextSpent = if (credit.charge) spent + 1 else spent
        check(nextSpent <= FREE_ANALYSES)
        val nextRecognized = (listOf(credit.placement) + recognized).take(20)
        check(preferences.edit().putInt("spent", nextSpent)
            .putString("placements", nextRecognized.joinToString(",")).commit())
        spent = nextSpent
        recognized = nextRecognized
    }

    data class Credit(val placement: String, val charge: Boolean, val remember: Boolean)

    companion object {
        const val FREE_ANALYSES = 3
    }
}
