package org.titube.app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.CompletableDeferred
import net.openid.appauth.AuthState
import net.openid.appauth.AuthorizationException
import net.openid.appauth.AuthorizationRequest
import net.openid.appauth.AuthorizationResponse
import net.openid.appauth.AuthorizationService
import net.openid.appauth.AuthorizationServiceConfiguration
import net.openid.appauth.ResponseTypeValues
import org.titube.core.YouTubeOAuthBackend
import org.titube.core.YouTubeOAuthSession
import org.titube.ytdata.YouTubeSubscriptionsClient
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.suspendCoroutine

class AppAuthYouTubeBackend(
    context: Context,
    private val clientId: String = BuildConfig.GOOGLE_OAUTH_CLIENT_ID,
) : YouTubeOAuthBackend {

    private val appContext = context.applicationContext
    private val authService = AuthorizationService(appContext)
    private val secureStore = KeystoreOAuthStorage(appContext)
    private var pendingAuthResult: CompletableDeferred<AuthState>? = null
    @Volatile
    var activityLauncher: ((Intent) -> Unit)? = null

    override val isConfigured: Boolean =
        CLIENT_ID_REGEX.matches(clientId)

    override fun loadSaved(): Pair<String, YouTubeOAuthSession>? {
        if (!isConfigured) return null
        val saved = secureStore.load() ?: return null
        val authState = runCatching { AuthState.jsonDeserialize(saved.second) }.getOrNull() ?: return null
        return saved.first to AppAuthSession(authService, authState)
    }

    override suspend fun authorize(): YouTubeOAuthSession {
        if (!isConfigured) error("Google OAuth client ID is not configured.")
        val launcher = activityLauncher ?: error("No active Activity available to launch OAuth.")
        val prefix = clientId.substringBefore(".apps.googleusercontent.com")
        val redirectUri = Uri.parse("com.googleusercontent.apps.$prefix:/oauth2callback")
        val config = AuthorizationServiceConfiguration(
            Uri.parse("https://accounts.google.com/o/oauth2/v2/auth"),
            Uri.parse("https://oauth2.googleapis.com/token"),
        )
        val request = AuthorizationRequest.Builder(
            config,
            clientId,
            ResponseTypeValues.CODE,
            redirectUri,
        )
            .setScopes(YouTubeSubscriptionsClient.SCOPE)
            .setAdditionalParameters(mapOf("prompt" to "select_account consent", "access_type" to "offline"))
            .build()

        val deferred = CompletableDeferred<AuthState>()
        pendingAuthResult = deferred
        val intent = authService.getAuthorizationRequestIntent(request)
        launcher(intent)
        val state = deferred.await()
        return AppAuthSession(authService, state)
    }

    fun handleActivityResult(resultCode: Int, data: Intent?) {
        val deferred = pendingAuthResult ?: return
        pendingAuthResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            deferred.completeExceptionally(IllegalStateException("Authorization canceled"))
            return
        }
        val response = AuthorizationResponse.fromIntent(data)
        val ex = AuthorizationException.fromIntent(data)
        val authState = AuthState(response, ex)
        if (response == null) {
            deferred.completeExceptionally(ex ?: IllegalStateException("Authorization failed"))
            return
        }
        authService.performTokenRequest(response.createTokenExchangeRequest()) { tokenResp, tokenEx ->
            authState.update(tokenResp, tokenEx)
            if (tokenResp != null) {
                deferred.complete(authState)
            } else {
                deferred.completeExceptionally(tokenEx ?: IllegalStateException("Token exchange failed"))
            }
        }
    }

    override fun save(session: YouTubeOAuthSession, channelId: String) {
        val appSession = session as? AppAuthSession ?: error("Unexpected session type")
        secureStore.save(channelId, appSession.authState.jsonSerializeString())
    }

    override fun removeSaved() {
        secureStore.clear()
    }

    fun dispose() {
        authService.dispose()
    }

    private class AppAuthSession(
        private val service: AuthorizationService,
        val authState: AuthState,
    ) : YouTubeOAuthSession {
        override val isAuthorized: Boolean get() = authState.isAuthorized

        override suspend fun freshAccessToken(): String = suspendCoroutine { cont ->
            authState.performActionWithFreshTokens(service) { accessToken, _, ex ->
                if (accessToken != null) {
                    cont.resume(accessToken)
                } else {
                    cont.resumeWithException(ex ?: IllegalStateException("Unable to refresh OAuth token"))
                }
            }
        }
    }

    companion object {
        private val CLIENT_ID_REGEX = Regex("^[0-9]+-[a-zA-Z0-9_-]+\\.apps\\.googleusercontent\\.com$")
    }
}

/**
 * Encrypts OAuth state JSON using an Android Keystore AES-256-GCM key before persisting in SharedPreferences.
 */
private class KeystoreOAuthStorage(context: Context) {
    private val prefs = context.getSharedPreferences("titube_oauth_secure", Context.MODE_PRIVATE)

    fun save(channelId: String, authStateJson: String) {
        val key = getOrCreateKey()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val ciphertext = cipher.doFinal(authStateJson.toByteArray(Charsets.UTF_8))
        prefs.edit()
            .putString(KEY_CHANNEL_ID, channelId)
            .putString(KEY_IV, Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
            .putString(KEY_DATA, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
            .apply()
    }

    fun load(): Pair<String, String>? {
        val channelId = prefs.getString(KEY_CHANNEL_ID, null) ?: return null
        val ivB64 = prefs.getString(KEY_IV, null) ?: return null
        val dataB64 = prefs.getString(KEY_DATA, null) ?: return null
        return runCatching {
            val key = getOrCreateKey()
            val cipher = Cipher.getInstance(TRANSFORMATION)
            val spec = GCMParameterSpec(128, Base64.decode(ivB64, Base64.NO_WRAP))
            cipher.init(Cipher.DECRYPT_MODE, key, spec)
            val plain = cipher.doFinal(Base64.decode(dataB64, Base64.NO_WRAP)).decodeToString()
            channelId to plain
        }.getOrNull()
    }

    fun clear() {
        prefs.edit().clear().apply()
    }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "titube_oauth_aes_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val KEY_CHANNEL_ID = "channel_id"
        private const val KEY_IV = "iv"
        private const val KEY_DATA = "data"
    }
}
