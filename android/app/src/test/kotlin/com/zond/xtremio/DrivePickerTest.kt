package com.zond.xtremio

import android.app.Activity
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The pending-pick state and cancel/error rules of [DrivePicker], run on the
 * JVM through [DrivePickerState].
 *
 * Adding Robolectric or Mockito to `android/app/build.gradle.kts` would
 * improve this test setup. With them, tests could exercise [DrivePicker] and
 * [MainActivity.onActivityResult] directly against Android `Intent`, `Bundle`,
 * `Activity`, and `MethodChannel` types instead of stopping at the internal
 * [DrivePickerState] seam.
 */
class DrivePickerTest {
    @Test
    fun `backing out of the picker reports cancelled instead of pick_failed`() {
        var parsed = false
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { /* picker is now on screen */ },
            parseIntent = {
                parsed = true
                error("should not parse a cancelled activity result")
            },
        )
        var reply: DrivePickReply? = null
        state.pick { reply = it }

        val handled = state.onActivityResult(
            DrivePicker.REQUEST_PICK,
            Activity.RESULT_CANCELED,
            null,
        )

        assertTrue(handled)
        assertFalse(parsed)
        assertEquals(DrivePickReply.Error("cancelled", null), reply)
    }

    @Test
    fun `a cancelled Play services ApiException reports cancelled`() {
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { /* picker is now on screen */ },
            parseIntent = { throw ApiException(Status(CommonStatusCodes.CANCELED)) },
        )
        var reply: DrivePickReply? = null
        state.pick { reply = it }

        val handled = state.onActivityResult(
            DrivePicker.REQUEST_PICK,
            Activity.RESULT_OK,
            null,
        )

        assertTrue(handled)
        assertEquals(DrivePickReply.Error("cancelled", null), reply)
    }

    @Test
    fun `a non-cancelled Play services failure reports pick_failed`() {
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { /* picker is now on screen */ },
            parseIntent = { throw ApiException(Status(CommonStatusCodes.INTERNAL_ERROR)) },
        )
        var reply: DrivePickReply? = null
        state.pick { reply = it }

        state.onActivityResult(DrivePicker.REQUEST_PICK, Activity.RESULT_OK, null)

        val error = reply as DrivePickReply.Error
        assertEquals("pick_failed", error.code)
        assertTrue(error.message.orEmpty().startsWith("ApiException:"))
    }

    @Test
    fun `a synchronous launch failure clears pending so the next pick is not busy`() {
        var attempts = 0
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { deliver ->
                attempts += 1
                if (attempts == 1) {
                    throw IllegalStateException("authorize failed synchronously")
                }
                deliver(
                    DrivePickReply.Success(
                        mapOf("serverAuthCode" to "code", "fileIds" to listOf("file-1")),
                    ),
                )
            },
            parseIntent = { error("unused") },
        )

        var first: DrivePickReply? = null
        state.pick { first = it }
        assertEquals(
            DrivePickReply.Error(
                "pick_failed",
                "IllegalStateException: authorize failed synchronously",
            ),
            first,
        )

        var second: DrivePickReply? = null
        state.pick { second = it }
        assertEquals(
            DrivePickReply.Success(
                mapOf("serverAuthCode" to "code", "fileIds" to listOf("file-1")),
            ),
            second,
        )
    }

    @Test
    fun `a second pick while one is on screen reports busy`() {
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { /* stays pending */ },
            parseIntent = { error("unused") },
        )
        var first: DrivePickReply? = null
        var second: DrivePickReply? = null
        state.pick { first = it }
        state.pick { second = it }

        assertNull(first)
        assertEquals(DrivePickReply.Error("busy", "A pick is already on screen."), second)
    }

    @Test
    fun `an unrelated request code is ignored and leaves the pending pick intact`() {
        val answer = mapOf("serverAuthCode" to "code", "fileIds" to listOf("file-1"))
        val state = DrivePickerState(
            playServicesReady = { true },
            launch = { /* stays pending */ },
            parseIntent = { DrivePickReply.Success(answer) },
        )
        var reply: DrivePickReply? = null
        state.pick { reply = it }

        assertFalse(state.onActivityResult(DrivePicker.REQUEST_PICK + 1, Activity.RESULT_CANCELED, null))
        assertNull(reply)

        assertTrue(state.onActivityResult(DrivePicker.REQUEST_PICK, Activity.RESULT_OK, null))
        assertEquals(DrivePickReply.Success(answer), reply)
    }

    @Test
    fun `unavailable Play services reports unavailable without launching`() {
        var launched = false
        val state = DrivePickerState(
            playServicesReady = { false },
            launch = { launched = true },
            parseIntent = { error("unused") },
        )
        var reply: DrivePickReply? = null
        state.pick { reply = it }

        assertFalse(launched)
        assertEquals(
            DrivePickReply.Error("unavailable", "Google Play services is not available."),
            reply,
        )
    }
}
