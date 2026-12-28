package com.dsh.bilinative.core

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.net.BvKeyStore
import com.dsh.bilinative.theme.BvTheme
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Dual-account session coordinator matching iOS dual-slot architecture:
 * - MainAccountListener fires ONLY when main slot switches or main account logs in/out/expires.
 * - SlotsListener fires on ANY slot change or default comment slot change without disrupting playback/drafts.
 */
object AccountSession {
    fun interface MainAccountListener {
        fun onMainAccountChanged(snapshot: AccountsSnapshot)
    }

    fun interface SlotsListener {
        fun onAccountSlotsChanged(snapshot: AccountsSnapshot)
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val mainListeners = CopyOnWriteArraySet<MainAccountListener>()
    private val slotListeners = CopyOnWriteArraySet<SlotsListener>()

    @Volatile
    private var cachedSnapshot: AccountsSnapshot = BiliModels.parseAccountsSnapshot(null)
    @Volatile
    private var restoreReady = CompletableDeferred<Unit>()

    suspend fun awaitRestored() {
        restoreReady.await()
    }

    fun addMainListener(listener: MainAccountListener) {
        mainListeners.add(listener)
    }

    fun removeMainListener(listener: MainAccountListener) {
        mainListeners.remove(listener)
    }

    fun addSlotsListener(listener: SlotsListener) {
        slotListeners.add(listener)
    }

    fun removeSlotsListener(listener: SlotsListener) {
        slotListeners.remove(listener)
    }

    fun snapshot(): AccountsSnapshot {
        return try {
            BiliModels.parseAccountsSnapshot(BiliCore.accountsSnapshot()).also { cachedSnapshot = it }
        } catch (_: Throwable) {
            cachedSnapshot
        }
    }

    fun isMainLoggedIn(): Boolean {
        val main = cachedSnapshot.mainAccount()
        return main != null && main.loggedIn && !main.expired
    }

    fun mainMid(): Long = cachedSnapshot.mainAccount()?.mid ?: 0L

    fun slotForMid(mid: Long): Int {
        if (mid <= 0L) return -1
        return BiliCore.accountSlotForMid(mid)
    }

    fun initAndRestore(context: Context) {
        BvKeyStore.init(context)
        val signal = CompletableDeferred<Unit>()
        restoreReady = signal
        scope.launch {
            withContext(Dispatchers.IO) {
                try {
                    for (slot in 0..1) {
                        val cred = BvKeyStore.loadCredential(slot)
                        if (!cred.isNullOrBlank()) {
                            BiliCore.loginRestoreSlot(slot, cred)
                        }
                    }
                    val savedMain = BvKeyStore.loadMainSlot()
                    val savedComment = BvKeyStore.loadDefaultCommentSlot()
                    BiliCore.accountSetMainSlot(savedMain)
                    BiliCore.accountSetDefaultCommentSlot(savedComment)
                    try {
                        BiliCore.stateSetThemeDark(if (BvTheme.isDark) 1 else 0)
                    } catch (_: Throwable) {
                    }
                    cachedSnapshot = snapshot()
                } catch (_: Throwable) {
                } finally {
                    signal.complete(Unit)
                }
            }
            validateAllRestoredSlots()
        }
    }

    private suspend fun validateAllRestoredSlots() {
        val snap = snapshot()
        var anyExpired = false
        var mainChanged = false

        for (slotInfo in snap.slots) {
            if (!slotInfo.loggedIn) continue
            val valid = validateSlotOnServer(slotInfo.slot)
            if (!valid) {
                anyExpired = true
                if (slotInfo.slot == snap.mainSlot) {
                    mainChanged = true
                }
            } else if (slotInfo.slot == snap.mainSlot) {
                mainChanged = true
            }
        }

        val updated = snapshot()
        notifySlotsChanged(updated)
        if (mainChanged || anyExpired) {
            notifyMainChanged(updated)
        }
    }

    suspend fun validateSlotOnServer(slot: Int): Boolean = withContext(Dispatchers.IO) {
        val navUrl = BiliCore.apiNavUrl() ?: return@withContext false
        val resp = BvHttpClient.rawGetResponse(navUrl, accountSlot = slot).getOrElse {
            return@withContext true
        }
        if (resp.body.isBlank()) return@withContext true
        val rc = BiliCore.ingestNavValidatedForSlot(slot, resp.body)
        if (rc == 0) {
            return@withContext true
        }
        val code = try {
            JSONObject(resp.body).optInt("code", -1)
        } catch (_: Throwable) {
            -1
        }
        if (code == -101) {
            BiliCore.accountMarkSlotExpired(slot)
            return@withContext false
        }
        false
    }

    suspend fun onQrLoginConfirmed(slot: Int, credentialJson: String, redirectUrl: String) {
        withContext(Dispatchers.IO) {
            if (redirectUrl.isNotBlank()) {
                val extraCookies = BvHttpClient.followCrossDomainCookies(redirectUrl)
                if (extraCookies.isNotBlank()) {
                    BiliCore.loginIngestCookie(extraCookies)
                }
            }
            val refreshedLogin = BiliModels.parseLoginSnapshot(BiliCore.loginSnapshot())
            val finalCred = if (!refreshedLogin?.credentialJson.isNullOrBlank()) {
                refreshedLogin!!.credentialJson
            } else {
                credentialJson
            }
            if (finalCred.isNotBlank()) {
                BvKeyStore.saveCredential(slot, finalCred)
            }
            validateSlotOnServer(slot)
        }
        val updated = snapshot()
        notifySlotsChanged(updated)
        if (slot == updated.mainSlot) {
            notifyMainChanged(updated)
        }
    }

    fun setMainSlot(slot: Int): Boolean {
        val prevMain = snapshot().mainSlot
        val rc = BiliCore.accountSetMainSlot(slot)
        if (rc != 0) return false
        BvKeyStore.saveMainSlot(slot)
        val updated = snapshot()
        notifySlotsChanged(updated)
        if (prevMain != updated.mainSlot) {
            notifyMainChanged(updated)
        }
        return true
    }

    fun setDefaultCommentSlot(slot: Int): Boolean {
        val rc = BiliCore.accountSetDefaultCommentSlot(slot)
        if (rc != 0) return false
        BvKeyStore.saveDefaultCommentSlot(slot)
        notifySlotsChanged(snapshot())
        return true
    }

    fun logoutSlot(slot: Int) {
        val prevMain = snapshot().mainSlot
        BiliCore.loginLogoutSlot(slot)
        BvKeyStore.deleteCredential(slot)
        val updated = snapshot()
        notifySlotsChanged(updated)
        if (slot == prevMain || prevMain != updated.mainSlot) {
            notifyMainChanged(updated)
        }
    }

    fun markSlotExpired(slot: Int) {
        BiliCore.accountMarkSlotExpired(slot)
        val updated = snapshot()
        notifySlotsChanged(updated)
        if (slot == updated.mainSlot) {
            notifyMainChanged(updated)
        }
    }

    private fun notifySlotsChanged(snap: AccountsSnapshot) {
        mainHandler.post {
            for (l in slotListeners) l.onAccountSlotsChanged(snap)
        }
    }

    private fun notifyMainChanged(snap: AccountsSnapshot) {
        mainHandler.post {
            for (l in mainListeners) l.onMainAccountChanged(snap)
        }
    }
}
