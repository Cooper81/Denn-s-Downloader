package de.cooper81.denns_downloader

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Lesen und Schreiben in einem Ordner, den der Nutzer in der Ordnerauswahl
 * angetippt hat. Android gibt der App damit Zugriff auf genau diesen Ordner,
 * ohne ein weiteres Recht. Pfade wie "/Filme/Titel/x.mkv" gelten darin.
 */
class DeviceFolder(private val activity: Activity) {
    private val workers = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())
    private val files = ConcurrentHashMap<Int, ParcelFileDescriptor>()
    private val streams = ConcurrentHashMap<Int, FileOutputStream>()
    private val handles = AtomicInteger()
    private var picking: MethodChannel.Result? = null

    private val resolver get() = activity.contentResolver

    fun call(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "pick") return pick(result)
        workers.execute {
            try {
                val value = run(call)
                main.post { result.success(value) }
            } catch (error: Exception) {
                val name = error.javaClass.simpleName
                main.post { result.error(name, "Speicherzugriff: $name", null) }
            }
        }
    }

    private fun pick(result: MethodChannel.Result) {
        picking?.success(null)
        picking = result
        try {
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                ),
                PICK,
            )
        } catch (error: ActivityNotFoundException) {
            picking = null
            result.error("unavailable", "Keine Ordnerauswahl", null)
        }
    }

    fun onResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != PICK) return false
        val result = picking ?: return true
        picking = null
        val tree = if (code == Activity.RESULT_OK) data?.data else null
        if (tree != null) {
            // Die Erlaubnis soll auch nach einem Neustart gelten.
            resolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }
        result.success(tree?.toString())
        return true
    }

    private fun run(call: MethodCall): Any? {
        if (call.method == "write") {
            val channel = streams.getValue(call.argument<Int>("handle")!!).channel
            val buffer = ByteBuffer.wrap(call.argument<ByteArray>("data")!!)
            var position = call.argument<Number>("offset")!!.toLong()
            while (buffer.hasRemaining()) position += channel.write(buffer, position)
            return null
        }
        if (call.method == "close") {
            val handle = call.argument<Int>("handle")!!
            streams.remove(handle)?.close()
            files.remove(handle)?.close()
            return null
        }
        val tree = Uri.parse(call.argument<String>("tree")!!)
        val path = call.argument<String>("path")!!
        return when (call.method) {
            "list" -> {
                val folder = find(tree, path) ?: throw FileNotFoundException()
                children(tree, folder.id).map {
                    mapOf("name" to it.name, "dir" to it.isFolder, "size" to it.size)
                }
            }
            "size" -> find(tree, path)?.size
            "mkdirs" -> {
                makeFolders(tree, parts(path))
                null
            }
            "open" -> open(tree, path, call.argument<Boolean>("truncate")!!)
            "read" -> read(
                tree,
                path,
                call.argument<Number>("offset")!!.toLong(),
                call.argument<Int>("length")!!,
            )
            "rename" -> {
                rename(tree, path, call.argument<String>("to")!!)
                null
            }
            "delete" -> {
                find(tree, path)?.let { delete(tree, it) }
                null
            }
            "deleteEmpty" -> {
                val folder = find(tree, path)
                // Der gewählte Ordner selbst bleibt immer.
                if (folder != null && folder.isFolder && parts(path).isNotEmpty() &&
                    children(tree, folder.id).all { it.name.lowercase() in LEFTOVERS }
                ) {
                    delete(tree, folder)
                }
                null
            }
            else -> throw UnsupportedOperationException()
        }
    }

    private data class Entry(
        val id: String,
        val name: String,
        val isFolder: Boolean,
        val size: Long,
    )

    private fun parts(path: String) = path.split('/').filter { it.isNotEmpty() }

    private fun uri(tree: Uri, id: String) =
        DocumentsContract.buildDocumentUriUsingTree(tree, id)

    private fun children(tree: Uri, parent: String): List<Entry> {
        val found = mutableListOf<Entry>()
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
        )
        resolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent),
            columns, null, null, null,
        )?.use {
            while (it.moveToNext()) {
                found += Entry(
                    it.getString(0),
                    it.getString(1),
                    it.getString(2) == Document.MIME_TYPE_DIR,
                    it.getLong(3),
                )
            }
        }
        return found
    }

    private fun child(tree: Uri, parent: String, name: String): Entry? {
        val all = children(tree, parent)
        return all.firstOrNull { it.name == name }
            ?: all.firstOrNull { it.name.equals(name, ignoreCase = true) }
    }

    private fun find(tree: Uri, path: String): Entry? {
        var entry = Entry(DocumentsContract.getTreeDocumentId(tree), "", true, 0)
        for (name in parts(path)) {
            entry = child(tree, entry.id, name) ?: return null
        }
        return entry
    }

    private fun create(tree: Uri, parent: String, name: String, type: String): String {
        val created = DocumentsContract.createDocument(resolver, uri(tree, parent), type, name)
            ?: throw FileNotFoundException()
        return DocumentsContract.getDocumentId(created)
    }

    /** Legt fehlende Ordner an, auch wenn mehrere Downloads das gleichzeitig wollen. */
    @Synchronized
    private fun makeFolders(tree: Uri, names: List<String>): String {
        var id = DocumentsContract.getTreeDocumentId(tree)
        for (name in names) {
            id = child(tree, id, name)?.id
                ?: create(tree, id, name, Document.MIME_TYPE_DIR)
        }
        return id
    }

    private fun open(tree: Uri, path: String, truncate: Boolean): Int {
        val names = parts(path)
        val parent = makeFolders(tree, names.dropLast(1))
        val id = child(tree, parent, names.last())?.id
            ?: create(tree, parent, names.last(), "application/octet-stream")
        val file = resolver.openFileDescriptor(uri(tree, id), if (truncate) "rwt" else "rw")
            ?: throw FileNotFoundException()
        val handle = handles.incrementAndGet()
        files[handle] = file
        streams[handle] = FileOutputStream(file.fileDescriptor)
        return handle
    }

    private fun read(tree: Uri, path: String, offset: Long, length: Int): ByteArray {
        val entry = find(tree, path) ?: throw FileNotFoundException()
        val file = resolver.openFileDescriptor(uri(tree, entry.id), "r")
            ?: throw FileNotFoundException()
        file.use {
            FileInputStream(it.fileDescriptor).use { stream ->
                val buffer = ByteBuffer.allocate(length)
                var position = offset
                while (buffer.hasRemaining()) {
                    val count = stream.channel.read(buffer, position)
                    if (count < 0) break
                    position += count
                }
                return buffer.array().copyOf(buffer.position())
            }
        }
    }

    /** Benennt innerhalb desselben Ordners um und ersetzt eine vorhandene Datei. */
    private fun rename(tree: Uri, from: String, to: String) {
        val source = find(tree, from) ?: throw FileNotFoundException()
        find(tree, to)?.let { if (it.id != source.id) delete(tree, it) }
        DocumentsContract.renameDocument(resolver, uri(tree, source.id), parts(to).last())
    }

    private fun delete(tree: Uri, entry: Entry) {
        DocumentsContract.deleteDocument(resolver, uri(tree, entry.id))
    }

    companion object {
        private const val PICK = 4711
        private val LEFTOVERS = setOf("@eadir", ".ds_store", "thumbs.db", "desktop.ini")
    }
}
