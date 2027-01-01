package app.stormgate.client

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.io.IOException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Последняя конфигурация для запуска без экрана: после перезапуска процесса системой и для постоянной VPN.
 * Шифруется ключом из Android Keystore, который не покидает устройство.
 */
class SecretFile(context: Context, name: String) {
    private val file = AtomicFile(File(context.noBackupFilesDir, name))

    fun write(text: String) {
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val body = cipher.iv + cipher.doFinal(text.toByteArray())
        val stream = file.startWrite()
        try {
            stream.write(body)
            file.finishWrite(stream)
        } catch (error: IOException) {
            file.failWrite(stream)
            throw error
        }
    }

    /** `null`: файла нет, он повреждён или Keystore потерял ключ. Восстанавливать тогда нечего. */
    fun read(): String? = try {
        val body = file.readFully()
        val cipher = Cipher.getInstance(TRANSFORM)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, body, 0, NONCE))
        String(cipher.doFinal(body, NONCE, body.size - NONCE))
    } catch (_: Exception) {
        null
    }

    fun delete() {
        file.delete()
        // AtomicFile.delete() does not report failed filesystem deletions.
        // A stale committed or legacy backup must not survive account removal.
        val base = file.baseFile
        if (listOf(base, File(base.path + ".new"), File(base.path + ".bak")).any { it.exists() }) {
            throw IOException("Recovery plan could not be removed")
        }
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
            init(
                KeyGenParameterSpec.Builder(ALIAS, purposes)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALIAS = "stormgate.plan"
        const val TRANSFORM = "AES/GCM/NoPadding"
        const val NONCE = 12
    }
}
