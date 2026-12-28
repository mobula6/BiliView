package com.dsh.bilinative.ui.comment

import android.content.Context
import android.view.ViewGroup
import com.dsh.bilinative.core.AccountSession
import com.dsh.bilinative.core.BiliCore
import com.dsh.bilinative.core.BiliModels
import com.dsh.bilinative.core.CommentItem
import com.dsh.bilinative.net.BvEndpoints
import com.dsh.bilinative.net.BvHttpClient
import com.dsh.bilinative.ui.account.QrLoginDialog
import com.dsh.bilinative.ui.common.BvComponents
import com.dsh.bilinative.ui.common.BvDialog

/**
 * Shared comment mutation helpers (like, hate, own-account-slot delete)
 * used by CommentsPanel and CommentDetailPanel without duplicating network logic.
 */
object CommentMutations {
    suspend fun toggleLike(
        context: Context,
        toastHost: ViewGroup,
        oid: Long,
        replyType: Int,
        item: CommentItem,
    ): CommentItem? {
        if (!AccountSession.isMainLoggedIn()) {
            QrLoginDialog(context, 0).show()
            return null
        }
        val desired = !item.liked
        val body = BiliCore.apiCommentLikeBodyWithType(oid, replyType, item.rpid, if (desired) 1 else 0)
            ?: return null
        BiliCore.socialBeginCommentLike(item.rpid, if (desired) 1 else 0, item.likeCount)
        val resp = BvHttpClient.rawPostResponse(BvEndpoints.COMMENT_LIKE, body, accountSlot = -1).getOrNull()
        val parsed = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
        val ok = parsed?.ok == true
        BiliCore.socialFinishCommentLike(item.rpid, if (ok) 1 else 0)
        if (!ok) {
            BvComponents.showToast(toastHost, parsed?.message?.ifBlank { "操作失败" } ?: "网络异常", isError = true)
            return null
        }
        val nextCount = (item.likeCount + if (desired) 1L else -1L).coerceAtLeast(0L)
        return item.copy(liked = desired, hated = if (desired) false else item.hated, likeCount = nextCount)
    }

    suspend fun toggleHate(
        context: Context,
        toastHost: ViewGroup,
        oid: Long,
        replyType: Int,
        item: CommentItem,
    ): CommentItem? {
        if (!AccountSession.isMainLoggedIn()) {
            QrLoginDialog(context, 0).show()
            return null
        }
        val desired = !item.hated
        val body = BiliCore.apiCommentHateBodyWithType(oid, replyType, item.rpid, if (desired) 1 else 0)
            ?: return null
        BiliCore.socialBeginCommentHate(item.rpid, if (desired) 1 else 0, if (item.liked) 1 else 0, item.likeCount)
        val resp = BvHttpClient.rawPostResponse(BvEndpoints.COMMENT_HATE, body, accountSlot = -1).getOrNull()
        val parsed = resp?.let { BiliModels.parseActionResult(BiliCore.parseActionResult(it.body)) }
        val ok = parsed?.ok == true
        BiliCore.socialFinishCommentHate(item.rpid, if (ok) 1 else 0)
        if (!ok) {
            BvComponents.showToast(toastHost, parsed?.message?.ifBlank { "操作失败" } ?: "网络异常", isError = true)
            return null
        }
        val nextLike = if (desired && item.liked) (item.likeCount - 1L).coerceAtLeast(0L) else item.likeCount
        return item.copy(hated = desired, liked = if (desired) false else item.liked, likeCount = nextLike)
    }

    fun confirmDeleteOwnComment(
        context: Context,
        item: CommentItem,
        onConfirm: (ownerSlot: Int) -> Unit,
    ) {
        val ownerSlot = AccountSession.slotForMid(item.mid)
        if (ownerSlot < 0) return
        BvDialog.confirm(
            context = context,
            title = "删除评论",
            message = "确定要使用对应作者账号 (槽位 ${ownerSlot + 1}) 删除这条评论吗？",
            confirmText = "删除",
            cancelText = "取消",
            destructive = true,
        ) {
            onConfirm(ownerSlot)
        }
    }

    suspend fun executeDelete(
        toastHost: ViewGroup,
        ownerSlot: Int,
        oid: Long,
        replyType: Int,
        rpid: Long,
    ): Boolean {
        val body = BiliCore.apiCommentDeleteBodyForSlot(ownerSlot, oid, replyType, rpid)
        if (body.isNullOrBlank()) {
            BvComponents.showToast(toastHost, BiliCore.lastError().ifBlank { "删评失败" }, isError = true)
            return false
        }
        val resp = BvHttpClient.rawPostResponse(BvEndpoints.COMMENT_DEL, body, accountSlot = ownerSlot).getOrElse {
            BvComponents.showToast(toastHost, "删评失败：${it.message ?: "网络异常"}", isError = true)
            return false
        }
        if (resp.code == 412) {
            BvComponents.showToast(toastHost, "触发风控限制 (HTTP 412)", isError = true)
            return false
        }
        val res = BiliModels.parseCommentWriteResult(BiliCore.parseCommentWriteResult(resp.body, 0))
        if (res.authExpired) {
            AccountSession.markSlotExpired(ownerSlot)
            BvComponents.showToast(toastHost, "作者账号登录已过期，请重登后删评", isError = true)
            return false
        }
        if (!res.ok) {
            BvComponents.showToast(toastHost, res.message.ifBlank { "删评失败" }, isError = true)
            return false
        }
        BvComponents.showToast(toastHost, "评论已删除")
        return true
    }
}
