package uz.shs.better_player_plus

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DisplayModeMatcherTest {
    private val m60 = DisplayModeMatcher.Mode(1, 1080, 2400, 60f)
    private val m90 = DisplayModeMatcher.Mode(2, 1080, 2400, 90f)
    private val m120 = DisplayModeMatcher.Mode(3, 1080, 2400, 120f)
    private val m48 = DisplayModeMatcher.Mode(4, 1080, 2400, 48f)
    private val m120lo = DisplayModeMatcher.Mode(5, 720, 1600, 120f)
    private val all = listOf(m60, m90, m120, m48, m120lo)

    @Test
    fun film_prefers_highest_multiple_same_resolution() {
        assertEquals(3, DisplayModeMatcher.pick(23.976f, m60, all))
        assertEquals(3, DisplayModeMatcher.pick(24f, m60, all))
    }

    @Test
    fun pal_25_has_no_multiple_here() {
        assertEquals(0, DisplayModeMatcher.pick(25f, m60, all))
    }

    @Test
    fun thirty_and_sixty() {
        assertEquals(3, DisplayModeMatcher.pick(30f, m60, all))
        assertEquals(3, DisplayModeMatcher.pick(29.97f, m60, all))
        assertEquals(3, DisplayModeMatcher.pick(60f, m90, all))
    }

    @Test
    fun unknown_rate_leaves_system_choice() {
        assertEquals(0, DisplayModeMatcher.pick(null, m60, all))
        assertEquals(0, DisplayModeMatcher.pick(0f, m60, all))
        assertEquals(0, DisplayModeMatcher.pick(500f, m60, all))
    }

    @Test
    fun multiples() {
        assertTrue(DisplayModeMatcher.isMultiple(48f, 23.976f))
        assertTrue(DisplayModeMatcher.isMultiple(59.94f, 29.97f))
        assertFalse(DisplayModeMatcher.isMultiple(60f, 25f))
        assertFalse(DisplayModeMatcher.isMultiple(90f, 24f))
    }
}
