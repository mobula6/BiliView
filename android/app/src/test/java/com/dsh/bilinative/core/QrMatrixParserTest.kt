package com.dsh.bilinative.core

import com.dsh.bilinative.ui.account.QrMatrixParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class QrMatrixParserTest {

    @Test
    fun parsesFlatModulesFromRustEncoder() {
        val bits = "1010".repeat(21 * 21 / 4 + 1).substring(0, 21 * 21)
        val raw = """{"size":21,"modules":"$bits"}"""
        val parsed = QrMatrixParser.parse(raw)
        assertNotNull(parsed)
        assertEquals(21, parsed!!.size)
        assertEquals(21 * 21, parsed.flatBits.length)
        assertEquals(bits, parsed.flatBits)
    }

    @Test
    fun parsesRowsFallbackFormat() {
        val raw = """{"size":3,"rows":["101","010","101"]}"""
        val parsed = QrMatrixParser.parse(raw)
        assertNotNull(parsed)
        assertEquals(3, parsed!!.size)
        assertEquals("101010101", parsed.flatBits)
    }

    @Test
    fun rejectsMalformedOrTruncatedPayloads() {
        assertNull(QrMatrixParser.parse(null))
        assertNull(QrMatrixParser.parse(""))
        assertNull(QrMatrixParser.parse("""{"size":0,"modules":""}"""))
        assertNull(QrMatrixParser.parse("""{"size":21,"modules":"1010"}"""))
        assertNull(QrMatrixParser.parse("""{"size":3,"rows":["101","010"]}"""))
        assertNull(QrMatrixParser.parse("""not json"""))
    }
}
