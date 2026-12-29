package com.mhzk.calico

import java.nio.ByteBuffer
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** Portable backups are independent of the device vault and app PIN. */
internal object BackupFormat {
    const val MAX_BYTES = 32 * 1024 * 1024

    private const val SALT_BYTES = 16
    private const val IV_BYTES = 12
    private const val TAG_BYTES = 16
    private const val ROUNDS = 600000
    private const val PBKDF2_SHA256: Byte = 1
    private val legacyMagic = "CAL1".toByteArray(Charsets.US_ASCII)
    private val magic = "CAL2".toByteArray(Charsets.US_ASCII)
    private val random = SecureRandom()

    class Unsupported : Exception()
    class Invalid : Exception()
    class AuthenticationFailed : Exception()

    fun encode(password: String, ledger: String): ByteArray {
        require(password.length >= 12)
        val data = ledger.toByteArray(Charsets.UTF_8)
        val salt = ByteArray(SALT_BYTES).also(random::nextBytes)
        val header = ByteBuffer.allocate(4 + 1 + 4 + SALT_BYTES)
            .put(magic).put(PBKDF2_SHA256).putInt(ROUNDS).put(salt).array()
        if (data.size > MAX_BYTES - header.size - IV_BYTES - TAG_BYTES) throw Invalid()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(password, salt, ROUNDS))
        check(cipher.iv.size == IV_BYTES)
        cipher.updateAAD(header)
        return header + cipher.iv + cipher.doFinal(data)
    }

    fun decode(password: String, bytes: ByteArray): String {
        if (bytes.size !in 4..MAX_BYTES) throw Invalid()
        val version = bytes.copyOfRange(0, 4)
        val legacy = version.contentEquals(legacyMagic)
        if (!legacy && !version.contentEquals(magic)) throw Unsupported()
        val offset = if (legacy) 4 else 9
        val headerSize = offset + SALT_BYTES
        if (bytes.size < headerSize + IV_BYTES + TAG_BYTES) throw Invalid()
        val rounds = if (legacy) ROUNDS else ByteBuffer.wrap(bytes, 5, 4).int
        if (!legacy && (bytes[4] != PBKDF2_SHA256 || rounds != ROUNDS)) {
            throw Unsupported()
        }
        val salt = bytes.copyOfRange(offset, headerSize)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(password, salt, rounds),
            GCMParameterSpec(TAG_BYTES * 8, bytes, headerSize, IV_BYTES))
        if (!legacy) cipher.updateAAD(bytes, 0, headerSize)
        val start = headerSize + IV_BYTES
        return try {
            String(cipher.doFinal(bytes, start, bytes.size - start), Charsets.UTF_8)
        } catch (_: AEADBadTagException) {
            throw AuthenticationFailed()
        }
    }

    private fun key(password: String, salt: ByteArray, rounds: Int): SecretKeySpec {
        val chars = password.toCharArray()
        val spec = PBEKeySpec(chars, salt, rounds, 256)
        chars.fill('\u0000')
        return try {
            val bytes = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
                .generateSecret(spec).encoded
            try {
                SecretKeySpec(bytes, "AES")
            } finally {
                bytes.fill(0)
            }
        } finally {
            spec.clearPassword()
        }
    }
}
