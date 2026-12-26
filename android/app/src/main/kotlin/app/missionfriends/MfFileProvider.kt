package app.missionfriends

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * 대화방 파일을 휴대폰의 다른 앱(PDF·오피스 보기 앱)에 넘기는 읽기 전용 제공 부품(2026-12-27 C).
 * 앱 임시 폴더의 mf_files 아래 파일만 준다(그 밖 경로·쓰기는 거절). 밖으로 공개되지 않고(exported=false),
 * 보기 요청에 붙인 한 번 읽기 허락(FLAG_GRANT_READ_URI_PERMISSION)으로만 열린다 — androidx FileProvider를 더하지 않으려고 직접 둔다.
 */
class MfFileProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    private fun fileOf(uri: Uri): File? {
        val ctx = context ?: return null
        val root = rootOf(ctx.cacheDir)
        val segments = uri.pathSegments
        if (segments.isEmpty()) return null
        val f = File(root, segments.joinToString(File.separator)).canonicalFile
        return if (f.path.startsWith(root.path + File.separator) && f.isFile) f else null
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("read only")
        val f = fileOf(uri) ?: throw FileNotFoundException()
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String? = fileOf(uri)?.let { mimeOf(it.name) }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
        val f = fileOf(uri) ?: return null
        val cols = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val row: List<Any?> = cols.map {
            when (it) {
                OpenableColumns.DISPLAY_NAME -> f.name
                OpenableColumns.SIZE -> f.length()
                else -> null
            }
        }
        return MatrixCursor(cols).apply { addRow(row.toTypedArray<Any?>()) }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0

    companion object {
        const val DIR = "mf_files"

        fun rootOf(cacheDir: File): File = File(cacheDir, DIR).canonicalFile

        /** 웹 src/lib/constants.ts MESSAGE_FILE_TYPES와 같은 네 형식 */
        fun mimeOf(name: String): String? = when (name.substringAfterLast('.', "").lowercase()) {
            "pdf" -> "application/pdf"
            "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
            "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            else -> null
        }
    }
}
