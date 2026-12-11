package com.motomatic.chessbestmove

import android.app.Application
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.FileProvider
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

internal enum class MoveFormat { Words, Notation, Both }
internal enum class Progress { Reading, Searching }

internal sealed interface Screen {
    data object Home : Screen
    data object History : Screen
    data object Settings : Screen
    data class Edit(val board: ImportedBoard, val issues: List<String> = emptyList(),
                    val cameraPhoto: Boolean = false) : Screen {
        val needsConfirmation: Boolean get() = cameraPhoto || board.doubts.isNotEmpty()
    }
    data class Result(val answer: MoveAnswer, val saved: Boolean, val previousMove: String? = null) : Screen
    data class Terminal(val board: ImportedBoard, val kind: String) : Screen
}

internal class ChessViewModel(application: Application, private val savedState: SavedStateHandle) : AndroidViewModel(application) {
    private val analyzer = AndroidAnalyzer(application)
    private val store = HistoryStore(application)
    private val screenshots = LatestScreenshots(application.contentResolver)
    private val preferences = application.getSharedPreferences("analysis-preferences", 0)
    private val allowance = AnalysisAllowance(application)
    val billing = PlayBilling(application, viewModelScope)
    private val oneOperation = Mutex()
    private var job: Job? = null
    private var lastAutomaticImage: LatestScreenshots.Image? = null
    private val cameraDirectory = File(application.cacheDir, "camera-photos")
    private val pendingCameraPhoto: File?
        get() = (savedState.get<Any>(CAMERA_PHOTO) as? String)
            ?.takeIf { it == File(it).name && it.startsWith("capture-") && it.endsWith(".jpg") }
            ?.let { File(cameraDirectory, it) }
            ?.takeIf(File::isFile)
    var pickerOpen = false
    val externalImageRequestOpen: Boolean get() = pickerOpen || pendingCameraPhoto != null

    var screen by mutableStateOf<Screen>(Screen.Home)
        private set
    var progress by mutableStateOf<Progress?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var history by mutableStateOf<List<MoveAnswer>>(emptyList())
        private set
    var thinkTime by mutableStateOf(preferences.getInt("think-time", 1000).takeIf { it in TIMES } ?: 1000)
        private set
    var moveFormat by mutableStateOf(
        runCatching { MoveFormat.valueOf(preferences.getString("move-format", "") ?: "") }
            .getOrDefault(MoveFormat.Words)
    )
        private set
    var variedMoves by mutableStateOf(preferences.getBoolean("varied-moves", true))
        private set
    var screenshotFolder by mutableStateOf(preferences.getString("screenshot-folder", null)?.let(Uri::parse))
        private set
    var analyzeOnOpen by mutableStateOf(preferences.getBoolean("analyze-on-open", true))
        private set
    var freeRemaining by mutableStateOf(allowance.remaining)
        private set
    var checkoutOpen by mutableStateOf(false)
        private set
    private var pendingAnalysis: (suspend () -> Unit)? = null

    init {
        billing.refresh()
        viewModelScope.launch {
            history = withContext(Dispatchers.IO) { runCatching { store.read() }.getOrDefault(emptyList()) }
        }
    }

    fun import(uri: Uri) = work(Progress.Reading) { readAndAnalyze(uri) }

    fun beginCameraCapture(): Uri? {
        if (externalImageRequestOpen || progress != null) return null
        error = null
        val file = try {
            cameraDirectory.mkdirs()
            File.createTempFile("capture-", ".jpg", cameraDirectory)
        } catch (_: Exception) {
            error = "cameraUnavailable"
            return null
        }
        savedState[CAMERA_PHOTO] = file.name
        val app = getApplication<Application>()
        return try {
            FileProvider.getUriForFile(app, "${app.packageName}.camera-photos", file)
        } catch (_: IllegalArgumentException) {
            cameraLaunchFailed()
            null
        }
    }

    fun finishCameraCapture(hasPhoto: Boolean) {
        val file = pendingCameraPhoto
        savedState.remove<Any>(CAMERA_PHOTO)
        if (!hasPhoto) {
            file?.delete()
            return
        }
        if (file == null) {
            error = "invalidImage"
            return
        }
        work(Progress.Reading, cleanup = { file.delete() }) {
            val board = onWorker { analyzer.recognize(analyzer.decode(Uri.fromFile(file))) }
            screen = Screen.Edit(board, cameraPhoto = true)
        }
    }

    fun cameraLaunchFailed() {
        finishCameraCapture(hasPhoto = false)
        error = "cameraUnavailable"
    }

    fun foreground() {
        if (analyzeOnOpen && progress == null && !externalImageRequestOpen && !checkoutOpen &&
            screen !is Screen.Edit && screen != Screen.Settings) {
            analyzeLatest(automatic = true)
        }
    }

    fun analyzeLatest(automatic: Boolean = false) {
        val folder = screenshotFolder ?: return
        work(if (automatic) null else Progress.Reading, quiet = automatic) {
            val newest = onWorker { screenshots.find(folder) } ?: throw AnalysisProblem("noScreenshot")
            if (automatic && newest == lastAutomaticImage) return@work
            lastAutomaticImage = newest
            progress = Progress.Reading
            readAndAnalyze(newest.uri, automatic)
        }
    }

    fun linkFolder(folder: Uri) {
        try {
            screenshots.retain(folder)
            screenshotFolder?.takeIf { it != folder }?.let(screenshots::release)
            screenshotFolder = folder
            lastAutomaticImage = null
            preferences.edit().putString("screenshot-folder", folder.toString()).apply()
        } catch (_: Exception) {
            error = "folderUnavailable"
        }
    }

    fun unlinkFolder() {
        screenshotFolder?.let(screenshots::release)
        screenshotFolder = null
        lastAutomaticImage = null
        preferences.edit().remove("screenshot-folder").apply()
    }

    fun configureAnalyzeOnOpen(enabled: Boolean) {
        analyzeOnOpen = enabled
        preferences.edit().putBoolean("analyze-on-open", enabled).apply()
    }

    private suspend fun readAndAnalyze(uri: Uri, automatic: Boolean = false) {
        val requestedMode = variedMoves
        val pixels = onWorker { analyzer.decode(uri) }
        val known = onWorker {
            val matches = store.read().filter { pixels.fingerprint in it.fingerprints }
            matches.firstOrNull { it.varied == requestedMode } ?: matches.firstOrNull()
        }
        when {
            known == null -> {
                val board = onWorker { analyzer.recognize(pixels) }
                if (board.doubts.isNotEmpty()) screen = Screen.Edit(board)
                else analyze(board, thinkTime, allowSaved = true, varied = requestedMode, automatic = automatic)
            }
            known.varied == requestedMode -> screen = Screen.Result(known, saved = true)
            else -> analyze(manual(known.fen).copy(whiteAtBottom = known.whiteAtBottom,
                inferredCastling = known.inferredCastling, fingerprint = pixels.fingerprint),
                thinkTime, allowSaved = true, varied = requestedMode, automatic = automatic)
        }
    }

    fun showCheckout() {
        checkoutOpen = true
        billing.refresh(catalog = true)
    }

    fun closeCheckout() {
        pendingAnalysis = null
        checkoutOpen = false
    }

    fun resumePurchasedAnalysis() {
        if (!billing.hasPro) return
        val pending = pendingAnalysis ?: return
        closeCheckout()
        work(Progress.Searching, action = pending)
    }

    override fun onCleared() {
        billing.close()
        super.onCleared()
    }

    fun openHome() {
        job?.cancel()
        progress = null
        error = null
        screen = Screen.Home
    }

    fun showSettings() { screen = Screen.Settings }
    fun showHistory() { screen = Screen.History }
    fun dismissError() { error = null }
    fun openAnswer(answer: MoveAnswer) { screen = Screen.Result(answer, saved = true) }

    fun edit(board: ImportedBoard = manual(Fen.EMPTY)) {
        screen = Screen.Edit(board)
    }

    fun edit(answer: MoveAnswer) {
        edit(manual(answer.fen).copy(whiteAtBottom = answer.whiteAtBottom,
            inferredCastling = answer.inferredCastling))
    }

    fun confirm(board: ImportedBoard) = work(Progress.Searching) {
        analyze(board, thinkTime, allowSaved = true)
    }

    fun inspectFen(value: String) = work(Progress.Reading) {
        val parsed = onWorker { analyzer.validate(value) }
        val board = manual(parsed.getString("fen"))
        screen = Screen.Edit(board, parsed.optJSONArray("issues").strings())
    }

    fun thinkLonger(answer: MoveAnswer, time: Int) = work(Progress.Searching) {
        val board = manual(answer.fen).copy(whiteAtBottom = answer.whiteAtBottom,
            fingerprint = answer.fingerprints.firstOrNull(), inferredCastling = answer.inferredCastling)
        analyze(board, time, allowSaved = false, previous = answer.san, varied = answer.varied)
    }

    fun removeCastle(answer: MoveAnswer) = work(Progress.Searching) {
        val fen = Fen.parse(answer.fen)
        val right = when (answer.move.getString("castle")) {
            "king" -> if (fen.blackToMove) 'k' else 'K'
            "queen" -> if (fen.blackToMove) 'q' else 'Q'
            else -> return@work
        }
        val board = manual(fen.copy(castling = fen.castling.filterNot { it == right }).encode())
            .copy(whiteAtBottom = answer.whiteAtBottom, inferredCastling = true,
                fingerprint = answer.fingerprints.firstOrNull())
        analyze(board, answer.thinkTime, allowSaved = true, varied = answer.varied)
    }

    fun setTime(milliseconds: Int) {
        if (milliseconds in TIMES) {
            thinkTime = milliseconds
            preferences.edit().putInt("think-time", milliseconds).apply()
        }
    }

    fun setFormat(format: MoveFormat) {
        moveFormat = format
        preferences.edit().putString("move-format", format.name).apply()
    }

    fun configureVariations(enabled: Boolean) {
        variedMoves = enabled
        preferences.edit().putBoolean("varied-moves", enabled).apply()
    }

    fun delete(answer: MoveAnswer) = changeHistory {
        it.filterNot { item -> item.fen == answer.fen && item.varied == answer.varied }
    }
    fun clear() = changeHistory { emptyList() }

    private fun changeHistory(transform: (List<MoveAnswer>) -> List<MoveAnswer>) {
        viewModelScope.launch {
            try {
                history = onWorker { transform(store.read()).also(store::replace) }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                error = "history"
            }
        }
    }

    private suspend fun analyze(
        board: ImportedBoard, time: Int, allowSaved: Boolean, previous: String? = null, varied: Boolean = variedMoves,
        automatic: Boolean = false,
    ) {
        val validation = onWorker { analyzer.validate(board.fen) }
        val normalized = board.copy(fen = validation.getString("fen"))
        if (validation.has("terminal")) {
            screen = Screen.Terminal(normalized, validation.getString("terminal"))
            return
        }
        val issues = validation.optJSONArray("issues").strings()
        if (issues.isNotEmpty()) {
            screen = Screen.Edit(normalized, issues)
            return
        }
        if (allowSaved) {
            val match = history.firstOrNull {
                it.varied == varied && positionIdentity(it.fen) == positionIdentity(normalized.fen)
            }
            if (match != null) {
                history = onWorker {
                    store.remember(match.copy(whiteAtBottom = board.whiteAtBottom,
                        fingerprints = listOfNotNull(board.fingerprint) + match.fingerprints))
                }
                screen = Screen.Result(history.first(), saved = true)
                return
            }
        }
        billing.awaitInitialAccess()
        val pro = billing.hasPro
        progress = Progress.Searching
        val result = onWorker {
            val credit = allowance.authorize(normalized.fen, pro) ?: return@onWorker null
            val answer = analyzer.search(normalized, time, varied)
            val updatedHistory = store.remember(answer)
            allowance.commit(credit)
            Triple(answer, updatedHistory, allowance.remaining)
        }
        if (result == null) {
            if (!automatic) {
                pendingAnalysis = { analyze(normalized, time, allowSaved, previous, varied) }
                showCheckout()
            }
            return
        }
        val (answer, updatedHistory, remaining) = result
        freeRemaining = remaining
        history = updatedHistory
        screen = Screen.Result(answer, saved = false, previousMove = previous?.takeIf { it != answer.san })
    }

    private fun work(initial: Progress?, quiet: Boolean = false, cleanup: (() -> Unit)? = null,
                     action: suspend () -> Unit) {
        job?.cancel()
        progress = initial
        error = null
        val operation = viewModelScope.launch {
            try {
                action()
            } catch (error: CancellationException) {
                throw error
            } catch (problem: AnalysisProblem) {
                if (!quiet || problem.code !in SILENT_AUTOMATIC_ERRORS) error = problem.code
            } catch (_: LinkageError) {
                error = "engineUnavailable"
            } catch (_: Exception) {
                error = "unexpected"
            } finally {
                if (kotlin.coroutines.coroutineContext[Job]?.isActive == true) progress = null
            }
        }
        job = operation
        if (cleanup != null) operation.invokeOnCompletion { cleanup() }
    }

    private suspend fun <T> onWorker(operation: () -> T): T =
        oneOperation.withLock { withContext(Dispatchers.IO) { operation() } }

    companion object {
        val TIMES = listOf(500, 1000, 3000, 5000, 10000, 30000)
        private const val CAMERA_PHOTO = "pending-camera-photo"
        private val SILENT_AUTOMATIC_ERRORS = setOf("boardNotFound", "noScreenshot", "invalidImage", "folderUnavailable")
        fun manual(fen: String) = ImportedBoard(fen, true, emptyList(), emptySet(), null, false)
    }
}
