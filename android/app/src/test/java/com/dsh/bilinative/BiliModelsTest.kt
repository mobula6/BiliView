package com.dsh.bilinative

import com.dsh.bilinative.core.BiliModels
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BiliModelsTest {
    @Test
    fun formatDurationHandlesMinutesAndHours() {
        assertEquals("00:45", BiliModels.formatDuration(45))
        assertEquals("03:05", BiliModels.formatDuration(185))
        assertEquals("1:01:02", BiliModels.formatDuration(3662))
    }

    @Test
    fun normalizeHttpsUpgradesProtocol() {
        assertEquals("https://i0.hdslb.com/a.jpg", BiliModels.normalizeHttps("//i0.hdslb.com/a.jpg"))
        assertEquals("https://i0.hdslb.com/b.jpg", BiliModels.normalizeHttps("http://i0.hdslb.com/b.jpg"))
        assertEquals("https://i0.hdslb.com/c.jpg", BiliModels.normalizeHttps("https://i0.hdslb.com/c.jpg"))
    }

    @Test
    fun parsesFeedPageJsonFromRustShape() {
        val json = """
            {
              "version": 1,
              "source": 0,
              "has_more": true,
              "items": [
                {
                  "bvid": "BV1xx411c7mD",
                  "aid": 123,
                  "cid": 456,
                  "title": "测试视频",
                  "author": "UP主",
                  "author_mid": 789,
                  "cover": "https://i0.hdslb.com/1.jpg",
                  "duration": 125,
                  "play": 15000,
                  "danmaku": 320,
                  "reply": 12,
                  "like": 900,
                  "published_at": 1700000000,
                  "rank": 0,
                  "is_followed": true,
                  "rcmd_reason": "已关注",
                  "rcmd_reason_type": 1,
                  "is_popular": false
                }
              ]
            }
        """.trimIndent()
        val page = BiliModels.parseFeedPage(json)
        assertTrue(page.hasMore)
        assertEquals(1, page.items.size)
        assertEquals("BV1xx411c7mD", page.items[0].bvid)
        assertEquals("02:05", page.items[0].durationText)
        assertTrue(page.items[0].isFollowed)
    }

    @Test
    fun parsesAccountsAndSocialAndDynamicSnapshots() {
        val accJson = """
            {
              "version": 2,
              "main_slot": 1,
              "default_comment_slot": 0,
              "slots": [
                {"slot": 0, "logged_in": true, "has_csrf": true, "expired": false, "uname": "主号", "mid": 1001, "face": "//i0.hdslb.com/a.jpg"},
                {"slot": 1, "logged_in": false, "has_csrf": false, "expired": false, "uname": "", "mid": 0, "face": ""}
              ]
            }
        """.trimIndent()
        val acc = BiliModels.parseAccountsSnapshot(accJson)
        assertEquals(1, acc.mainSlot)
        assertEquals(0, acc.defaultCommentSlot)
        assertEquals("https://i0.hdslb.com/a.jpg", acc.slot(0)?.face)

        val socialJson = """
            {
              "version": 1,
              "bvid": "BV1xx411c7mD",
              "aid": 123,
              "mid": 99,
              "like": {"liked": true, "desired": true, "pending": false, "count": 42},
              "follow": {"followed": true, "desired": true, "pending": false},
              "favorite": {"favorited": false, "desired": false, "pending": false, "count": 5},
              "coin": {"given": 1, "limit": 2, "pending": false, "count": 8},
              "share_count": 3,
              "followers": 1000
            }
        """.trimIndent()
        val social = BiliModels.parseSocialSnapshot(socialJson)!!
        assertTrue(social.liked)
        assertEquals(1, social.coinGiven)
        assertEquals(1000L, social.followers)

        val writeJson = """
            {"ok": false, "rpid": 0, "code": -412, "message": "风控", "risk_control": true, "auth_expired": false}
        """.trimIndent()
        val writeRes = BiliModels.parseCommentWriteResult(writeJson)
        assertTrue(writeRes.riskControl)
        assertEquals(-412, writeRes.code)

        val dynJson = """
            {
              "version": 1,
              "offset": "999",
              "has_more": true,
              "items": [
                {
                  "id": "888",
                  "kind": "draw",
                  "title": "",
                  "article_id": 0,
                  "comment_oid": 777,
                  "comment_type": 11,
                  "author": "Alice",
                  "author_mid": 12,
                  "avatar": "//i0.hdslb.com/u.jpg",
                  "time": "10分钟前",
                  "location": "发布于 广东",
                  "text": "hello [doge]",
                  "emojis": [],
                  "images": ["//i0.hdslb.com/p1.jpg"],
                  "image_items": [{"url": "//i0.hdslb.com/p1.jpg", "width": 800, "height": 600}],
                  "image_total": 1,
                  "blocks": [],
                  "video": null,
                  "origin": null,
                  "like": 9,
                  "comment": 2,
                  "forward": 1
                }
              ]
            }
        """.trimIndent()
        val dyn = BiliModels.parseDynamicFeed(dynJson)
        assertEquals("999", dyn.offset)
        assertEquals(1, dyn.items.size)
        assertEquals("发布于 广东", dyn.items[0].location)
        assertEquals("https://i0.hdslb.com/p1.jpg", dyn.items[0].imageItems[0].url)

        val spaceJson = """
            {
              "version": 1,
              "profile": {
                "mid": 555,
                "name": "测试UP",
                "avatar": "//i0.hdslb.com/up.jpg",
                "sign": "简介",
                "level": 6,
                "verify": "知名UP主",
                "vip_status": 1,
                "followers": 12000,
                "following_count": 30,
                "followed": false,
                "videos": 50,
                "likes": 99999,
                "mcn_name": "测试机构"
              }
            }
        """.trimIndent()
        val sp = BiliModels.parseSpaceProfile(spaceJson)!!
        assertEquals("https://i0.hdslb.com/up.jpg", sp.avatar)
        assertEquals("测试机构", sp.mcnName)
    }

    @Test
    fun parsesCommentAtTargetsFromRustShape() {
        val json = """
            {
              "total": 1,
              "is_end": true,
              "limited": false,
              "reply_type": 1,
              "comments": [
                {
                  "rpid": 10001,
                  "oid": 20002,
                  "root": 0,
                  "parent": 0,
                  "mid": 30003,
                  "uname": "路人甲",
                  "avatar": "//i0.hdslb.com/a.jpg",
                  "level": 5,
                  "is_senior": false,
                  "is_vip": false,
                  "vip_pink_name": false,
                  "sub_reply_entry_text": "",
                  "is_up": false,
                  "is_top": false,
                  "up_liked": false,
                  "message": "你好 @测试UP主 快来看",
                  "reply_body": "你好 @测试UP主 快来看",
                  "time_text": "1分钟前",
                  "ctime": 1700000000,
                  "location": "",
                  "like": 3,
                  "liked": false,
                  "hated": false,
                  "reply_count": 0,
                  "reply_to_name": "",
                  "reply_to_mid": 0,
                  "at_targets": [{"name": "测试UP主", "mid": 987654}],
                  "emojis": [],
                  "jump_urls": [],
                  "pictures": [],
                  "replies": []
                }
              ]
            }
        """.trimIndent()
        val snap = BiliModels.parseCommentList(json)
        assertEquals(1, snap.items.size)
        val at = snap.items[0].atTargets
        assertEquals(1, at.size)
        assertEquals(987654L, at[0].mid)
        assertEquals("测试UP主", at[0].name)
    }

    @Test
    fun parsesSearchDefaultAndWriteActionResultsSafely() {
        val def = BiliModels.parseSearchDefault("""{"show_name":"热搜词","keyword":"真实词"}""")!!
        assertEquals("热搜词", def.showName)
        assertEquals("真实词", def.keyword)

        val fallbackDef = BiliModels.parseSearchDefault("""{"show_name":"","keyword":"仅关键词"}""")!!
        assertEquals("仅关键词", fallbackDef.showName)
        assertEquals("仅关键词", fallbackDef.keyword)

        val actionOk = BiliModels.parseActionResult("""{"ok":true,"code":0,"message":""}""")
        assertTrue(actionOk.ok)
        assertEquals(0, actionOk.code)

        val commentErr = BiliModels.parseCommentWriteResult(
            """{"ok":false,"rpid":0,"code":-101,"message":"账号未登录","risk_control":false,"auth_expired":true}""",
        )
        assertTrue(!commentErr.ok)
        assertTrue(commentErr.authExpired)
        assertEquals(-101, commentErr.code)
    }
}
