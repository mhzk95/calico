package com.mhzk.calico

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

class BackupFormatTest {
    private val password = "Calico sample password"
    private val ledger = """{"version":1,"owner":"Mira","accounts":[{"name":"Cash","opening":10050}],"theme":"system","next":1,"categories":["Food"],"entries":[],"through":{}}"""

    @Test
    fun cal2RoundTripAndAuthenticationFailures() {
        val backup = BackupFormat.encode(password, ledger)
        assertEquals("CAL2", String(backup.copyOfRange(0, 4), Charsets.US_ASCII))
        assertEquals(ledger, BackupFormat.decode(password, backup))
        assertThrows(BackupFormat.AuthenticationFailed::class.java) {
            BackupFormat.decode("A different password", backup)
        }
        val damaged = backup.clone().also {
            it[it.lastIndex] = (it.last().toInt() xor 1).toByte()
        }
        assertThrows(BackupFormat.AuthenticationFailed::class.java) {
            BackupFormat.decode(password, damaged)
        }
    }

    @Test
    fun readsOriginalCal1() {
        // Produce a fixture with the pre-CAL2 writer's wire format.
        val salt = ByteArray(16).also(SecureRandom()::nextBytes)
        val spec = PBEKeySpec(password.toCharArray(), salt, 600000, 256)
        val key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key.encoded, "AES"))
        val fixture = "CAL1".toByteArray(Charsets.US_ASCII) + salt + cipher.iv +
            cipher.doFinal(ledger.toByteArray(Charsets.UTF_8))
        spec.clearPassword()
        assertEquals(ledger, BackupFormat.decode(password, fixture))
    }

    @Test
    fun distinguishesUnknownAndIncompleteFormats() {
        assertThrows(BackupFormat.Unsupported::class.java) {
            BackupFormat.decode(password, "CAL9".toByteArray())
        }
        assertThrows(BackupFormat.Invalid::class.java) {
            BackupFormat.decode(password, "CAL2".toByteArray())
        }
    }
}
