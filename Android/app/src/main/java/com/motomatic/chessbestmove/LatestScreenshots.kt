package com.motomatic.chessbestmove

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document

internal class LatestScreenshots(private val resolver: ContentResolver) {
    data class Image(val uri: Uri, val lastModified: Long)

    fun retain(folder: Uri) {
        // Automatic reads use the chosen local folder and never query cloud providers.
        if (!DocumentsContract.isTreeUri(folder) || folder.authority != "com.android.externalstorage.documents") {
            throw AnalysisProblem("folderUnavailable")
        }
        resolver.takePersistableUriPermission(folder, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    fun release(folder: Uri) {
        runCatching { resolver.releasePersistableUriPermission(folder, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    }

    fun find(folder: Uri): Image? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(folder, DocumentsContract.getTreeDocumentId(folder))
        val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE, Document.COLUMN_LAST_MODIFIED)
        try {
            return resolver.query(children, columns, null, null, null)?.use { cursor ->
                var latest: Image? = null
                while (cursor.moveToNext()) {
                    if (cursor.getString(1)?.startsWith("image/") != true) continue
                    val uri = DocumentsContract.buildDocumentUriUsingTree(folder, cursor.getString(0))
                    val candidate = Image(uri, cursor.getLong(2))
                    val current = latest
                    if (current == null || candidate.lastModified > current.lastModified ||
                        (candidate.lastModified == current.lastModified && candidate.uri.toString() > current.uri.toString())) {
                        latest = candidate
                    }
                }
                latest
            }
        } catch (_: Exception) {
            throw AnalysisProblem("folderUnavailable")
        }
    }
}
