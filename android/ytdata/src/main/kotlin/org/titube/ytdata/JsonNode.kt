package org.titube.ytdata

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull

/**
 * Lightweight, null-safe wrapper around [JsonElement] tailored for deeply nested InnerTube payloads.
 */
@JvmInline
value class JsonNode(val element: JsonElement?) {
    val exists: Boolean
        get() = element != null && element !is JsonNull

    operator fun get(key: String): JsonNode =
        JsonNode((element as? JsonObject)?.get(key))

    operator fun get(index: Int): JsonNode =
        JsonNode((element as? JsonArray)?.getOrNull(index))

    val string: String?
        get() = (element as? JsonPrimitive)?.takeIf { it.isString }?.content

    val int: Int?
        get() = (element as? JsonPrimitive)?.intOrNull
            ?: (element as? JsonPrimitive)?.content?.toIntOrNull()

    val long: Long?
        get() = (element as? JsonPrimitive)?.longOrNull
            ?: (element as? JsonPrimitive)?.content?.toLongOrNull()

    val double: Double?
        get() = (element as? JsonPrimitive)?.doubleOrNull
            ?: (element as? JsonPrimitive)?.content?.toDoubleOrNull()

    val bool: Boolean?
        get() = (element as? JsonPrimitive)?.booleanOrNull

    val array: List<JsonNode>
        get() = (element as? JsonArray)?.map(::JsonNode) ?: emptyList()

    /**
     * Extracts display text from InnerTube text containers (`simpleText`, `content`, `runs`, or plain string).
     */
    val text: String?
        get() {
            if (!exists) return null
            if (element is JsonPrimitive && element.isString) return element.content
            val obj = element as? JsonObject ?: return null
            (obj["simpleText"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { return it }
            (obj["content"] as? JsonPrimitive)?.takeIf { it.isString }?.content?.let { return it }
            val runs = obj["runs"] as? JsonArray
            if (runs != null) {
                val joined = buildString {
                    for (run in runs) {
                        val part = ((run as? JsonObject)?.get("text") as? JsonPrimitive)
                            ?.takeIf { it.isString }?.content
                        if (part != null) append(part)
                    }
                }
                if (joined.isNotEmpty()) return joined
            }
            return null
        }

    fun collectNamed(targetKey: String): List<JsonNode> {
        val found = ArrayList<JsonNode>()
        collectRecursive(element, targetKey, found)
        return found
    }

    private fun collectRecursive(node: JsonElement?, targetKey: String, out: MutableList<JsonNode>) {
        when (node) {
            is JsonObject -> {
                node[targetKey]?.let { out.add(JsonNode(it)) }
                for ((key, value) in node) {
                    if (key != targetKey) collectRecursive(value, targetKey, out)
                }
            }
            is JsonArray -> {
                for (item in node) collectRecursive(item, targetKey, out)
            }
            else -> Unit
        }
    }

    companion object {
        val EMPTY = JsonNode(null)
        val json = Json {
            ignoreUnknownKeys = true
            isLenient = true
        }

        fun parse(raw: String): JsonNode? =
            runCatching { JsonNode(json.parseToJsonElement(raw)) }.getOrNull()
    }
}
