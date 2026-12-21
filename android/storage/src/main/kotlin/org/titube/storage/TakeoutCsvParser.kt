package org.titube.storage

import org.titube.core.ChannelSummary
import org.titube.core.YouTubeID
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.text.Normalizer

class TakeoutCsvException(message: String) : Exception(message)

object TakeoutCsvParser {
    private val DIACRITICS = Regex("\\p{InCombiningDiacriticalMarks}+")

    fun parseChannels(data: ByteArray): List<ChannelSummary> {
        val decoder = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        var text = try {
            decoder.decode(java.nio.ByteBuffer.wrap(data)).toString()
        } catch (_: CharacterCodingException) {
            throw TakeoutCsvException("The subscriptions file must be UTF-8 encoded.")
        }
        if (text.startsWith("\uFEFF")) text = text.drop(1)

        val rows = parseRows(text).filter { row -> row.any { it.isNotEmpty() } }
        val first = rows.firstOrNull()
        if (first == null || first.size < 3) {
            throw TakeoutCsvException("This file does not match a Google Takeout subscriptions export.")
        }

        val firstField = first[0].trim()
        val hasHeader = !YouTubeID.isValidChannel(firstField)
        if (hasHeader) {
            val folded = Normalizer.normalize(firstField, Normalizer.Form.NFD)
                .replace(DIACRITICS, "")
                .lowercase()
            if (!folded.contains("channel") && !folded.contains("chaine")) {
                throw TakeoutCsvException("This file does not match a Google Takeout subscriptions export.")
            }
        }

        return rows.drop(if (hasHeader) 1 else 0).mapNotNull { row ->
            if (row.size < 3) return@mapNotNull null
            val id = row[0].trim()
            if (!YouTubeID.isValidChannel(id)) return@mapNotNull null
            ChannelSummary(id = id, name = row[2].trim())
        }
    }

    private fun parseRows(text: String): List<List<String>> {
        val rows = ArrayList<List<String>>()
        var row = ArrayList<String>()
        val field = StringBuilder()
        var index = 0
        var quoted = false
        var afterQuote = false

        while (index < text.length) {
            val ch = text[index++]
            if (quoted) {
                if (ch == '"') {
                    if (index < text.length && text[index] == '"') {
                        field.append('"')
                        index++
                    } else {
                        quoted = false
                        afterQuote = true
                    }
                } else {
                    field.append(ch)
                }
                continue
            }

            when {
                ch == '"' && field.isEmpty() && !afterQuote -> quoted = true
                ch == ',' -> {
                    row.add(field.toString())
                    field.setLength(0)
                    afterQuote = false
                }
                ch == '\r' || ch == '\n' -> {
                    if (ch == '\r' && index < text.length && text[index] == '\n') index++
                    row.add(field.toString())
                    rows.add(row)
                    row = ArrayList()
                    field.setLength(0)
                    afterQuote = false
                }
                else -> {
                    if (ch == '"' || afterQuote) {
                        throw TakeoutCsvException("The subscriptions file contains an invalid CSV row.")
                    }
                    field.append(ch)
                }
            }
        }

        if (quoted) throw TakeoutCsvException("The subscriptions file contains an invalid CSV row.")
        if (row.isNotEmpty() || field.isNotEmpty() || afterQuote) {
            row.add(field.toString())
            rows.add(row)
        }
        return rows
    }
}
