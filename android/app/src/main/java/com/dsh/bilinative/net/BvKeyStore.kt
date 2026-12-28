package com.dsh.bilinative.net

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.security.KeyPairGeneratorSpec
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.dsh.bilinative.core.BvLogManager
import java.math.BigInteger
import java.nio.charset.StandardCharsets
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.SecureRandom
import java.util.Calendar
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.security.auth.x500.X500Principal

/**
 * Hardware-backed credential storage via AndroidKeyStore.
 * Slot 0 preserves the legacy `"bilibili"` key matching iOS BNKeychain.
 * Never logs or exposes plaintext secrets; uses AndroidKeyStore directly for API 21+.
 */
object BvKeyStore {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val KEY_ALIAS_GCM = "com.dsh.bilinative.cred.gcm.v1"
    private const val KEY_ALIAS_RSA = "com.dsh.bilinative.cred.rsa.v1"
    private const val PREFS_VAULT = "biliview_keystore_vault"

    private const val KEY_SLOT_0 = "bilibili"
    private const val KEY_SLOT_1 = "bilibili_slot_1"
    private const val KEY_MAIN_SLOT = "main_slot"
    private const val KEY_DEFAULT_COMMENT_SLOT = "default_comment_slot"

    private const val GCM_IV_LEN = 12
    private const val GCM_TAG_BITS = 128

    private var appContext: Context? = null
    private var prefs: SharedPreferences? = null

    fun init(context: Context) {
        val app = context.applicationContext
        appContext = app
        prefs = app.getSharedPreferences(PREFS_VAULT, Context.MODE_PRIVATE)
    }

    fun slotKey(slot: Int): String = if (slot == 1) KEY_SLOT_1 else KEY_SLOT_0

    fun saveMainSlot(slot: Int) {
        prefs?.edit()?.putInt(KEY_MAIN_SLOT, if (slot == 1) 1 else 0)?.apply()
    }

    fun loadMainSlot(): Int = prefs?.getInt(KEY_MAIN_SLOT, 0) ?: 0

    fun saveDefaultCommentSlot(slot: Int) {
        prefs?.edit()?.putInt(KEY_DEFAULT_COMMENT_SLOT, if (slot == 1) 1 else 0)?.apply()
    }

    fun loadDefaultCommentSlot(): Int = prefs?.getInt(KEY_DEFAULT_COMMENT_SLOT, 0) ?: 0

    fun saveCredential(slot: Int, credentialJson: String): Boolean {
        val p = prefs ?: return false
        if (credentialJson.isBlank()) return false
        return try {
            val payload = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                encryptGcm(credentialJson)
            } else {
                encryptRsaWrappedAes(credentialJson)
            }
            p.edit().putString(slotKey(slot), payload).apply()
            true
        } catch (t: Throwable) {
            BvLogManager.e("KeyStore saveCredential failed for slot $slot: ${t.javaClass.simpleName}")
            false
        }
    }

    fun loadCredential(slot: Int): String? {
        val p = prefs ?: return null
        val encoded = p.getString(slotKey(slot), null) ?: return null
        if (encoded.isBlank()) return null
        return try {
            when {
                encoded.startsWith("GCM1:") && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M -> {
                    decryptGcm(encoded.removePrefix("GCM1:"))
                }
                encoded.startsWith("RSA1:") -> {
                    decryptRsaWrappedAes(encoded.removePrefix("RSA1:"))
                }
                else -> null
            }
        } catch (t: Throwable) {
            BvLogManager.w("KeyStore loadCredential invalidated for slot $slot: ${t.javaClass.simpleName}")
            deleteCredential(slot)
            null
        }
    }

    fun deleteCredential(slot: Int) {
        prefs?.edit()?.remove(slotKey(slot))?.apply()
    }

    private fun loadKeyStore(): KeyStore {
        return KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
    }

    private fun getOrCreateGcmKey(resetIfInvalid: Boolean = false): SecretKey {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            throw IllegalStateException("GCM KeyStore requires API 23+")
        }
        val ks = loadKeyStore()
        if (resetIfInvalid && ks.containsAlias(KEY_ALIAS_GCM)) {
            ks.deleteEntry(KEY_ALIAS_GCM)
        }
        if (ks.containsAlias(KEY_ALIAS_GCM)) {
            val existing = ks.getKey(KEY_ALIAS_GCM, null) as? SecretKey
            if (existing != null) return existing
            ks.deleteEntry(KEY_ALIAS_GCM)
        }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS_GCM,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun encryptGcm(plaintext: String): String {
        val cipher = try {
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, getOrCreateGcmKey(false))
            }
        } catch (_: Throwable) {
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.ENCRYPT_MODE, getOrCreateGcmKey(true))
            }
        }
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext.toByteArray(StandardCharsets.UTF_8))
        val packed = ByteArray(1 + iv.size + ciphertext.size)
        packed[0] = iv.size.toByte()
        System.arraycopy(iv, 0, packed, 1, iv.size)
        System.arraycopy(ciphertext, 0, packed, 1 + iv.size, ciphertext.size)
        return "GCM1:" + Base64.encodeToString(packed, Base64.NO_WRAP)
    }

    private fun decryptGcm(blob: String): String? {
        val packed = Base64.decode(blob, Base64.NO_WRAP)
        if (packed.size < 2 + GCM_IV_LEN) return null
        val ivLen = packed[0].toInt() and 0xFF
        if (ivLen <= 0 || 1 + ivLen >= packed.size) return null
        val iv = packed.copyOfRange(1, 1 + ivLen)
        val ciphertext = packed.copyOfRange(1 + ivLen, packed.size)
        val ks = loadKeyStore()
        val key = ks.getKey(KEY_ALIAS_GCM, null) as? SecretKey ?: return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        val plain = cipher.doFinal(ciphertext)
        return String(plain, StandardCharsets.UTF_8)
    }

    @Suppress("DEPRECATION")
    private fun getOrCreateRsaPair(reset: Boolean = false): KeyStore.PrivateKeyEntry {
        val ctx = appContext ?: throw IllegalStateException("BvKeyStore not initialized")
        val ks = loadKeyStore()
        if (reset && ks.containsAlias(KEY_ALIAS_RSA)) {
            ks.deleteEntry(KEY_ALIAS_RSA)
        }
        if (ks.containsAlias(KEY_ALIAS_RSA)) {
            val entry = ks.getEntry(KEY_ALIAS_RSA, null) as? KeyStore.PrivateKeyEntry
            if (entry != null) return entry
            ks.deleteEntry(KEY_ALIAS_RSA)
        }
        val start = Calendar.getInstance()
        val end = Calendar.getInstance().apply { add(Calendar.YEAR, 25) }
        val spec = KeyPairGeneratorSpec.Builder(ctx)
            .setAlias(KEY_ALIAS_RSA)
            .setSubject(X500Principal("CN=BiliView"))
            .setSerialNumber(BigInteger.ONE)
            .setStartDate(start.time)
            .setEndDate(end.time)
            .build()
        val kpg = KeyPairGenerator.getInstance("RSA", ANDROID_KEYSTORE)
        kpg.initialize(spec)
        kpg.generateKeyPair()
        return ks.getEntry(KEY_ALIAS_RSA, null) as KeyStore.PrivateKeyEntry
    }

    private fun encryptRsaWrappedAes(plaintext: String): String {
        val entry = getOrCreateRsaPair(false)
        val rng = SecureRandom()
        val aesKeyBytes = ByteArray(16).also { rng.nextBytes(it) }
        val ivBytes = ByteArray(16).also { rng.nextBytes(it) }

        val rsaCipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        rsaCipher.init(Cipher.ENCRYPT_MODE, entry.certificate.publicKey)
        val wrappedKey = rsaCipher.doFinal(aesKeyBytes)

        val aesCipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        aesCipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(aesKeyBytes, "AES"), IvParameterSpec(ivBytes))
        val ciphertext = aesCipher.doFinal(plaintext.toByteArray(StandardCharsets.UTF_8))

        val out = Base64.encodeToString(wrappedKey, Base64.NO_WRAP) + "." +
            Base64.encodeToString(ivBytes, Base64.NO_WRAP) + "." +
            Base64.encodeToString(ciphertext, Base64.NO_WRAP)
        return "RSA1:$out"
    }

    private fun decryptRsaWrappedAes(blob: String): String? {
        val parts = blob.split('.')
        if (parts.size != 3) return null
        val wrappedKey = Base64.decode(parts[0], Base64.NO_WRAP)
        val ivBytes = Base64.decode(parts[1], Base64.NO_WRAP)
        val ciphertext = Base64.decode(parts[2], Base64.NO_WRAP)
        val ks = loadKeyStore()
        val entry = ks.getEntry(KEY_ALIAS_RSA, null) as? KeyStore.PrivateKeyEntry ?: return null

        val rsaCipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        rsaCipher.init(Cipher.DECRYPT_MODE, entry.privateKey)
        val aesKeyBytes = rsaCipher.doFinal(wrappedKey)

        val aesCipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        aesCipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(aesKeyBytes, "AES"), IvParameterSpec(ivBytes))
        val plain = aesCipher.doFinal(ciphertext)
        return String(plain, StandardCharsets.UTF_8)
    }
}
