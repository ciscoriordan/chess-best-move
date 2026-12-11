package com.motomatic.chessbestmove

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date

private val panel = Color(0xFFFAF8F0)
private val secondaryInk = Color(0xFF57524A)
private val controls = RoundedCornerShape(12.dp)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ChessApp(model: ChessViewModel, activity: Activity) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        model.pickerOpen = false
        uri?.let(model::import)
    }
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        model.pickerOpen = false
        uri?.let(model::linkFolder)
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture(), model::finishCameraCapture)
    val pick = {
        model.pickerOpen = true
        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    }
    val linkFolder = {
        model.pickerOpen = true
        folderPicker.launch(null)
    }
    val takePhoto = {
        model.beginCameraCapture()?.let { uri ->
            try {
                camera.launch(uri)
            } catch (_: ActivityNotFoundException) {
                model.cameraLaunchFailed()
            } catch (_: SecurityException) {
                model.cameraLaunchFailed()
            }
        }
        Unit
    }
    val screen = model.screen
    val loading = model.progress != null
    var fenDialog by rememberSaveable { mutableStateOf(false) }

    BackHandler(enabled = screen != Screen.Home || loading) { model.openHome() }

    val plex = FontFamily(Font(R.font.plex_sans))
    val default = Typography()
    val typography = default.copy(
        bodyLarge = default.bodyLarge.copy(fontFamily = plex),
        bodyMedium = default.bodyMedium.copy(fontFamily = plex),
        bodySmall = default.bodySmall.copy(fontFamily = plex),
        headlineMedium = default.headlineMedium.copy(fontFamily = plex, fontWeight = FontWeight.SemiBold),
        titleLarge = default.titleLarge.copy(fontFamily = plex, fontWeight = FontWeight.SemiBold),
        labelLarge = default.labelLarge.copy(fontFamily = plex, fontWeight = FontWeight.SemiBold),
    )
    MaterialTheme(
        colorScheme = lightColorScheme(primary = ArrowBlue, onPrimary = Color.White, background = Paper,
            onBackground = BoardInk, surface = Paper, onSurface = BoardInk, surfaceVariant = panel,
            onSurfaceVariant = secondaryInk, secondaryContainer = Color(0xFFE7E8D4), onSecondaryContainer = BoardInk),
        typography = typography,
    ) {
        Scaffold(
            contentWindowInsets = WindowInsets.safeDrawing,
            topBar = {
                TopAppBar(
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = Paper),
                    navigationIcon = {
                        if (screen != Screen.Home) CloseIcon(R.string.back, "‹", model::openHome)
                    },
                    title = {
                        when (screen) {
                            Screen.Home -> Image(painterResource(R.drawable.wordmark), stringResource(R.string.app_name),
                                Modifier.widthIn(max = 265.dp).fillMaxWidth().height(37.dp),
                                colorFilter = ColorFilter.tint(BoardInk))
                            Screen.History -> PageTitle(R.string.history)
                            Screen.Settings -> PageTitle(R.string.settings)
                            is Screen.Edit -> PageTitle(if (screen.needsConfirmation) R.string.check_position else R.string.edit_position)
                            else -> Unit
                        }
                    },
                    actions = {
                        if (screen == Screen.Home) CloseIcon(R.string.settings, "⚙") { if (!loading) model.showSettings() }
                    },
                )
            },
        ) { padding ->
            Box(Modifier.padding(padding).fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                if (screen == Screen.History) {
                    HistoryPanel(model, Modifier.widthIn(max = 610.dp).fillMaxWidth().padding(horizontal = 20.dp))
                } else {
                    Column(
                        Modifier.widthIn(max = 610.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                            .padding(horizontal = 20.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        model.progress?.let { progress ->
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                CircularProgressIndicator(Modifier.size(19.dp), strokeWidth = 2.dp)
                                Text(stringResource(if (progress == Progress.Reading) R.string.recognizing else R.string.analyzing))
                            }
                        }
                        when (screen) {
                            Screen.Home -> Home(pick, takePhoto, linkFolder, { model.analyzeLatest() }, { model.edit() },
                                { fenDialog = true }, model::showHistory, model.screenshotFolder != null, loading,
                                model.freeRemaining.takeUnless { model.billing.hasPro })
                            Screen.History -> Unit
                            Screen.Settings -> SettingsPanel(model, linkFolder)
                            is Screen.Edit -> Editor(screen, model::confirm, loading)
                            is Screen.Result -> ResultPanel(screen, model, pick, loading)
                            is Screen.Terminal -> {
                                ChessBoard(Fen.parse(screen.board.fen), screen.board.whiteAtBottom)
                                PageTitle(if (screen.kind == "checkmate") R.string.checkmate else R.string.stalemate)
                                Text(stringResource(R.string.no_legal_moves))
                                MainAction(R.string.analyze_new, pick, !loading)
                                TextButton({ model.edit(screen.board) }, enabled = !loading) { Text(stringResource(R.string.edit_position)) }
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                    }
                }
            }
        }

        if (model.checkoutOpen) {
            LaunchedEffect(model.billing.hasPro) { model.resumePurchasedAnalysis() }
            ProCheckout(model, activity)
        }
        if (fenDialog) {
            var fen by rememberSaveable { mutableStateOf("") }
            AlertDialog(
                onDismissRequest = { fenDialog = false },
                title = { DialogTitle(R.string.import_fen) { fenDialog = false } },
                text = {
                    OutlinedTextField(fen, { fen = it.take(150) }, Modifier.fillMaxWidth(),
                        label = { Text(stringResource(R.string.fen_label)) })
                },
                confirmButton = {
                    TextButton({ fenDialog = false; model.inspectFen(fen) }, enabled = fen.isNotBlank()) {
                        Text(stringResource(R.string.import_fen))
                    }
                },
            )
        }
        model.error?.let { code ->
            AlertDialog(
                onDismissRequest = model::dismissError,
                title = { DialogTitle(when (code) {
                    "boardNotFound" -> R.string.no_board
                    "cameraUnavailable" -> R.string.camera_unavailable
                    else -> R.string.check_position
                }, model::dismissError) },
                text = { Text(stringResource(when (code) {
                    "boardNotFound" -> R.string.no_board_detail
                    "invalidImage" -> R.string.invalid_image
                    "invalidPosition" -> R.string.invalid_fen
                    "classifier" -> R.string.classifier_error
                    "folderUnavailable" -> R.string.folder_unavailable
                    "noScreenshot" -> R.string.no_screenshot
                    "cameraUnavailable" -> R.string.camera_unavailable_detail
                    else -> R.string.engine_error
                })) },
                confirmButton = {
                    if (code == "boardNotFound" || code == "invalidImage") {
                        TextButton({ model.dismissError(); pick() }) { Text(stringResource(R.string.choose_screenshot)) }
                    }
                },
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Home(pick: () -> Unit, takePhoto: () -> Unit, linkFolder: () -> Unit, latest: () -> Unit, edit: () -> Unit,
                 fen: () -> Unit, history: () -> Unit, linked: Boolean, loading: Boolean, freeRemaining: Int?) {
    Text(stringResource(R.string.home_headline), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium)
    Text(stringResource(R.string.home_description), color = secondaryInk, style = MaterialTheme.typography.bodyLarge)
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        ChessBoard(Fen.parse(Fen.START), true, Modifier.widthIn(max = 432.dp))
    }
    if (linked) MainAction(R.string.analyze_latest, latest, !loading)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        val action = Modifier.weight(1f).heightIn(min = 52.dp)
        if (linked) {
            FilledTonalButton(pick, action, enabled = !loading, shape = controls) {
                Text(stringResource(R.string.choose_screenshot), textAlign = TextAlign.Center)
            }
        } else {
            MainAction(R.string.choose_screenshot, pick, !loading, action)
        }
        FilledTonalButton(takePhoto, action, enabled = !loading, shape = controls) {
            Text(stringResource(R.string.take_photo), textAlign = TextAlign.Center)
        }
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        FilledTonalButton(edit, enabled = !loading, shape = controls) { Text(stringResource(R.string.enter_position)) }
        FilledTonalButton(history, enabled = !loading, shape = controls) { Text(stringResource(R.string.history)) }
        TextButton(fen, enabled = !loading) { Text(stringResource(R.string.import_fen)) }
    }
    if (!linked) TextButton(linkFolder, enabled = !loading) { Text(stringResource(R.string.link_screenshot_folder)) }
    freeRemaining?.let { Text(pluralStringResource(R.plurals.free_remaining, it, it), color = secondaryInk) }
    Text(stringResource(R.string.fair_play), color = secondaryInk, style = MaterialTheme.typography.bodySmall)
}

@Composable
private fun ProCheckout(model: ChessViewModel, activity: Activity) {
    val billing = model.billing
    val offers = billing.offers.filter { !billing.lifetime && (!billing.subscribed || it.plan == ProPlan.Lifetime) }
    var selection by rememberSaveable { mutableStateOf(ProPlan.Lifetime) }
    val selected = offers.firstOrNull { it.plan == selection } ?: offers.firstOrNull()
    val manage = {
        val uri = Uri.parse("https://play.google.com/store/account/subscriptions?package=${activity.packageName}")
        activity.startActivity(Intent(Intent.ACTION_VIEW, uri))
    }
    AlertDialog(
        onDismissRequest = model::closeCheckout,
        title = { DialogTitle(R.string.pro_title, model::closeCheckout) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).selectableGroup(),
                verticalArrangement = Arrangement.spacedBy(9.dp)) {
                val details = when {
                    billing.lifetime -> R.string.pro_lifetime_active
                    billing.subscribed -> R.string.pro_subscription_active
                    model.freeRemaining == 0 -> R.string.pro_no_free
                    else -> R.string.pro_detail
                }
                Text(stringResource(details))
                offers.forEach { offer ->
                    val chosen = offer == selected
                    Row(Modifier.fillMaxWidth().selectable(chosen, enabled = !billing.busy,
                        role = Role.RadioButton) { selection = offer.plan }.padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        RadioButton(selected = chosen, onClick = null)
                        Column {
                            Text(stringResource(offer.plan.nameRes), style = MaterialTheme.typography.titleMedium)
                            val price = if (offer.trial) R.string.pro_trial_detail else offer.plan.detailRes
                            Text(stringResource(price, offer.price))
                        }
                    }
                }
                if (billing.subscribed) {
                    if (offers.isNotEmpty()) Text(stringResource(R.string.pro_cancel_separately))
                    TextButton(manage) { Text(stringResource(R.string.pro_manage)) }
                }
                if (billing.busy) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                billing.message?.let { Text(stringResource(it)) }
                TextButton({ billing.refresh(catalog = true, restore = true) }, enabled = !billing.busy) {
                    Text(stringResource(R.string.pro_restore))
                }
            }
        },
        confirmButton = {
            if (selected != null) {
                Button({ billing.buy(activity, selected) }, enabled = !billing.busy) {
                    Text(stringResource(if (selected.trial) R.string.pro_start_trial else R.string.pro_continue))
                }
            }
        },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Editor(screen: Screen.Edit, analyze: (ImportedBoard) -> Unit, loading: Boolean) {
    var fenText by rememberSaveable(screen.board.fen) { mutableStateOf(screen.board.fen) }
    var whiteAtBottom by rememberSaveable(screen.board.whiteAtBottom) { mutableStateOf(screen.board.whiteAtBottom) }
    var square by rememberSaveable { mutableStateOf<Int?>(null) }
    var changedSquares by rememberSaveable { mutableStateOf(intArrayOf()) }
    val fen = remember(fenText) { Fen.parse(fenText) }
    if (screen.needsConfirmation) {
        Text(stringResource(if (screen.cameraPhoto) R.string.check_photo_detail else R.string.check_position_detail),
            color = secondaryInk)
    }
    for (issue in screen.issues) Text(issue, color = MaterialTheme.colorScheme.error)
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        ChessBoard(fen, whiteAtBottom, Modifier.widthIn(max = 460.dp),
            flagged = screen.board.uncertain - changedSquares.toSet(), onSquare = { if (!loading) square = it })
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FilledTonalButton({
            fenText = fen.copy(blackToMove = !fen.blackToMove, enPassant = "-").encode()
        }, enabled = !loading, shape = controls) {
            Text(stringResource(if (fen.blackToMove) R.string.black_to_move else R.string.white_to_move))
        }
        FilledTonalButton({ whiteAtBottom = !whiteAtBottom }, enabled = !loading, shape = controls) {
            Text(stringResource(R.string.flip))
        }
        if (fen.pieces.all { it == null }) {
            TextButton({ fenText = Fen.START }, enabled = !loading) { Text(stringResource(R.string.start_position)) }
        }
    }
    Text(stringResource(R.string.castling_rights), style = MaterialTheme.typography.titleLarge)
    FlowRow {
        for ((right, label) in listOf('K' to "White O-O", 'Q' to "White O-O-O", 'k' to "Black O-O", 'q' to "Black O-O-O")) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                val selected = right in fen.castling
                Checkbox(selected, {
                    val selectedRights = if (it) fen.castling.replace("-", "") + right
                        else fen.castling.replace(right.toString(), "")
                    fenText = fen.copy(castling = "KQkq".filter { char -> char in selectedRights }).encode()
                }, enabled = !loading)
                Text(label)
            }
        }
    }
    MainAction(R.string.analyze_position, {
        val edited = fenText != screen.board.fen
        analyze(screen.board.copy(fen = fenText, whiteAtBottom = whiteAtBottom,
            inferredCastling = !edited && screen.board.inferredCastling))
    }, !loading)

    square?.let { selected ->
        AlertDialog(
            onDismissRequest = { square = null },
            title = {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.choose_piece, squareName(selected)), Modifier.weight(1f))
                    CloseIcon(R.string.close, "×") { square = null }
                }
            },
            text = {
                Column {
                    for (row in listOf("PNBRQK", "pnbrqk")) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            for (piece in row) {
                                val label = spokenPiece(piece)
                                Box(Modifier.weight(1f).heightIn(min = 48.dp)
                                    .clickable(role = Role.Button) {
                                        fenText = fen.replace(selected, piece).encode()
                                        changedSquares += selected
                                        square = null
                                    }.semantics { contentDescription = label },
                                    contentAlignment = Alignment.Center) {
                                    Text(chessGlyph(piece), fontFamily = FontFamily(Font(R.font.chess_pieces)),
                                        fontSize = 25.sp)
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton({
                    fenText = fen.replace(selected, null).encode()
                    changedSquares += selected
                    square = null
                }) { Text(stringResource(R.string.remove_piece)) }
            },
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ResultPanel(screen: Screen.Result, model: ChessViewModel, pick: () -> Unit, loading: Boolean) {
    val answer = screen.answer
    val original = remember(answer.fen) { Fen.parse(answer.fen) }
    val after = remember(answer.move) { Fen.parse(answer.move.getString("fenAfter")) }
    var whiteAtBottom by rememberSaveable(answer.fen) { mutableStateOf(answer.whiteAtBottom) }
    var playing by rememberSaveable(answer.fen, answer.san) { mutableStateOf(false) }
    var showingAfter by remember(answer.fen, answer.san) { mutableStateOf(false) }
    var timeOptions by rememberSaveable { mutableStateOf(false) }
    val animation = remember { Animatable(0f) }
    LaunchedEffect(playing, answer.fen, answer.san) {
        showingAfter = false
        animation.snapTo(0f)
        while (playing && isActive) {
            delay(800)
            animation.animateTo(1f, tween(290))
            showingAfter = true
            delay(1250)
            showingAfter = false
            animation.snapTo(0f)
        }
    }
    if (playing) PageTitle(if (showingAfter) R.string.after_move else R.string.start_position)
    val playbackLabel = stringResource(if (playing) R.string.stop_move else R.string.play_move)
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        ChessBoard(if (showingAfter) after else original, whiteAtBottom,
            Modifier.widthIn(max = 450.dp).clickable(onClickLabel = playbackLabel, role = Role.Button) { playing = !playing },
            from = answer.from.takeUnless { playing }, to = answer.to.takeUnless { playing },
            motion = if (playing && !showingAfter) MoveMotion(answer.from, answer.to, animation.value) else null)
    }
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = panel)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val words = moveText(answer)
            val notationFormat = model.moveFormat
            val piece = answer.move.getString("piece").first()
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
                Text(chessGlyph(piece.lowercaseChar()), fontFamily = FontFamily(Font(R.font.chess_pieces)),
                    fontSize = 29.sp, modifier = Modifier.clearAndSetSemantics {})
                Text(if (notationFormat == MoveFormat.Notation) answer.san else words,
                    Modifier.semantics { contentDescription = words; heading() }, style = MaterialTheme.typography.headlineMedium)
            }
            if (notationFormat == MoveFormat.Both) Text(answer.san, style = MaterialTheme.typography.titleLarge)
            val check = when {
                answer.san.endsWith("#") -> R.string.checkmate
                answer.san.endsWith("+") -> R.string.check
                else -> null
            }
            check?.let { Text(stringResource(it), color = secondaryInk) }
            if (answer.varied) Text(stringResource(R.string.varied_moves), color = ArrowBlue)
            val score = if (answer.mate) stringResource(R.string.mate_in, kotlin.math.abs(answer.score))
                else String.format(java.util.Locale.getDefault(), "%+.2f", (if (original.blackToMove) -answer.score else answer.score) / 100.0)
            Text("$score, ${stringResource(R.string.depth, answer.depth)}", color = secondaryInk)
            if (screen.saved) Text(stringResource(R.string.saved_analysis), color = secondaryInk)
            screen.previousMove?.let { Text(stringResource(R.string.better_move, it, answer.san)) }
        }
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FilledTonalButton({ whiteAtBottom = !whiteAtBottom }, shape = controls) { Text(stringResource(R.string.flip)) }
        FilledTonalButton({ model.edit(answer) }, enabled = !loading, shape = controls) { Text(stringResource(R.string.edit_position)) }
        if (answer.inferredCastling && answer.move.getString("castle").isNotEmpty()) {
            FilledTonalButton({ model.removeCastle(answer) }, enabled = !loading, shape = controls) {
                Text(stringResource(R.string.cant_castle))
            }
        }
    }
    MainAction(R.string.analyze_new, pick, !loading)
    if (model.screenshotFolder != null) {
        TextButton({ model.analyzeLatest() }, enabled = !loading) { Text(stringResource(R.string.analyze_latest)) }
    }
    if (answer.thinkTime < ChessViewModel.TIMES.last()) {
        TextButton({ timeOptions = true }, enabled = !loading) { Text(stringResource(R.string.think_longer)) }
    }
    if (timeOptions) {
        AlertDialog(
            onDismissRequest = { timeOptions = false },
            title = { DialogTitle(R.string.think_longer) { timeOptions = false } },
            text = {
                Column {
                    ChessViewModel.TIMES.filter { it > answer.thinkTime }.forEach { time ->
                        TextButton({ timeOptions = false; model.thinkLonger(answer, time) }) { Text(timeLabel(time)) }
                    }
                }
            },
            confirmButton = {},
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SettingsPanel(model: ChessViewModel, linkFolder: () -> Unit) {
    val context = LocalContext.current
    PageTitle(R.string.pro_title)
    if (!model.billing.hasPro) {
        val remaining = model.freeRemaining
        Text(pluralStringResource(R.plurals.free_remaining, remaining, remaining), color = secondaryInk)
    }
    FilledTonalButton(model::showCheckout, shape = controls) {
        Text(stringResource(if (model.billing.hasPro) R.string.pro_view_plan else R.string.pro_view_options))
    }
    PageTitle(R.string.screenshot_folder)
    Text(stringResource(R.string.screenshot_folder_detail), color = secondaryInk)
    FilledTonalButton(linkFolder, shape = controls) { Text(stringResource(R.string.link_screenshot_folder)) }
    if (model.screenshotFolder != null) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.analyze_on_open), Modifier.weight(1f))
            val description = stringResource(R.string.analyze_on_open)
            Switch(model.analyzeOnOpen, model::configureAnalyzeOnOpen,
                Modifier.semantics { contentDescription = description })
        }
        TextButton(model::unlinkFolder) { Text(stringResource(R.string.unlink_screenshot_folder)) }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.varied_moves), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
        val description = stringResource(R.string.varied_moves)
        Switch(model.variedMoves, model::configureVariations, Modifier.semantics { contentDescription = description })
    }
    Text(stringResource(R.string.varied_moves_detail), color = secondaryInk)
    PageTitle(R.string.think_time)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ChessViewModel.TIMES.forEach { time ->
            FilterChip(model.thinkTime == time, { model.setTime(time) }, { Text(timeLabel(time)) })
        }
    }
    PageTitle(R.string.move_format)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        MoveFormat.entries.forEach { format ->
            val label = when (format) {
                MoveFormat.Words -> R.string.format_words
                MoveFormat.Notation -> R.string.format_notation
                MoveFormat.Both -> R.string.format_both
            }
            FilterChip(model.moveFormat == format, { model.setFormat(format) }, { Text(stringResource(label)) })
        }
    }
    PageTitle(R.string.licenses)
    Text(stringResource(R.string.license_detail), color = secondaryInk)
    TextButton({
        val sourceTag = "android-v${BuildConfig.VERSION_NAME}-build.${BuildConfig.VERSION_CODE}"
        val sourceUrl = "https://github.com/ciscoriordan/chess-best-move/tree/$sourceTag"
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(sourceUrl)))
    }) { Text(stringResource(R.string.licenses)) }
    TextButton({
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://chessbestnextmove.com/android/privacy.html")))
    }) { Text(stringResource(R.string.privacy_policy)) }
}

@Composable
private fun HistoryPanel(model: ChessViewModel, modifier: Modifier) {
    var query by rememberSaveable { mutableStateOf("") }
    var confirm by rememberSaveable { mutableStateOf(false) }
    if (model.history.isEmpty()) {
        Text(stringResource(R.string.no_history), modifier.padding(vertical = 12.dp))
        return
    }
    val matches = model.history.filter {
        it.fen.contains(query, ignoreCase = true) || it.san.contains(query, ignoreCase = true)
    }
    LazyColumn(modifier, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(),
                label = { Text(stringResource(R.string.search_history)) }, singleLine = true)
        }
        items(matches, key = { "${positionIdentity(it.fen)}/${it.varied}" }) { answer ->
            Surface(shape = controls, color = panel) {
                Row(Modifier.fillMaxWidth().padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f).clickable { model.openAnswer(answer) }.padding(7.dp)) {
                        Text(moveText(answer), style = MaterialTheme.typography.titleLarge)
                        Text(DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(answer.timestamp)),
                            color = secondaryInk)
                    }
                    CloseIcon(R.string.delete_analysis, "×") { model.delete(answer) }
                }
            }
        }
        item { TextButton({ confirm = true }) { Text(stringResource(R.string.clear_history)) } }
    }
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { DialogTitle(R.string.clear_history) { confirm = false } },
            text = { Text(stringResource(R.string.clear_history_description)) },
            confirmButton = {
                TextButton({ confirm = false; model.clear() }) { Text(stringResource(R.string.clear_history)) }
            },
            dismissButton = { TextButton({ confirm = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

@Composable
private fun moveText(answer: MoveAnswer): String {
    val move = answer.move
    when (move.getString("castle")) {
        "king" -> return stringResource(R.string.castle_king)
        "queen" -> return stringResource(R.string.castle_queen)
    }
    val to = move.getString("toName")
    val piece = pieceKind(move.getString("piece").first())
    val action = when {
        move.getBoolean("enPassant") -> stringResource(R.string.move_en_passant, to)
        move.getBoolean("capture") -> stringResource(R.string.move_captures, piece, to)
        else -> stringResource(R.string.move_to, piece, to)
    }
    val promotion = move.optString("promotion").firstOrNull()
    return if (promotion == null) action else stringResource(R.string.move_promotion, action, pieceKind(promotion))
}

private fun timeLabel(milliseconds: Int): String =
    NumberFormat.getNumberInstance().format(milliseconds / 1000.0) + " s"

@Composable
private fun MainAction(label: Int, action: () -> Unit, enabled: Boolean = true, modifier: Modifier = Modifier.fillMaxWidth()) {
    Button(action, modifier.heightIn(min = 52.dp), enabled = enabled, shape = controls) {
        Text(stringResource(label), Modifier.padding(vertical = 5.dp), textAlign = TextAlign.Center)
    }
}

@Composable
private fun PageTitle(label: Int) {
    Text(stringResource(label), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)
}

@Composable
private fun DialogTitle(label: Int, close: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(label), Modifier.weight(1f))
        CloseIcon(R.string.close, "×", close)
    }
}

@Composable
private fun CloseIcon(label: Int, symbol: String, action: () -> Unit) {
    val description = stringResource(label)
    IconButton(action, Modifier.semantics { contentDescription = description }) {
        Text(symbol, Modifier.clearAndSetSemantics {}, fontSize = 24.sp)
    }
}
