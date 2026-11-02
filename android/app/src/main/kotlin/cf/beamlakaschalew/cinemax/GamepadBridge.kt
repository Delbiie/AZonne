package dev.beamlak.flixquest_v2

import android.content.Context
import android.hardware.input.InputManager
import android.os.Handler
import android.os.Looper
import android.view.InputDevice
import android.view.MotionEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Game controllers for the Flutter pad layer: which ones are connected (hot-plug), and what Android
 * only reports as motion events: the right stick, the D-pad as hat axes and L2 / R2 as analog
 * triggers. Buttons reach Flutter as key events on their own; the Dart side merges both, so a
 * button that arrives as a key and as an axis acts once.
 *
 * 4.7.8: a DualSense over Bluetooth also adds "Motion Sensors" and "Touchpad" devices (not pads),
 * and depending on the kernel driver and key layout its right stick and triggers sit on different
 * axes (see [layoutOf]); the D-pad is on HAT_X / HAT_Y.
 */
class GamepadBridge(context: Context, messenger: BinaryMessenger) :
    InputManager.InputDeviceListener {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val inputManager = context.getSystemService(Context.INPUT_SERVICE) as InputManager
    private var lastX = 0f
    private var lastY = 0f
    private var hatX = 0
    private var hatY = 0
    private val trigger = booleanArrayOf(false, false)

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "devices" -> result.success(names())
                else -> result.notImplemented()
            }
        }
        inputManager.registerInputDeviceListener(this, Handler(Looper.getMainLooper()))
    }

    private fun isPad(device: InputDevice): Boolean {
        if (device.isVirtual) return false
        val name = device.name ?: return false
        if (name.contains("Motion Sensors", true) || name.endsWith("Touchpad", true)) return false
        val sources = device.sources
        return (sources and InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD ||
            (sources and InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK
    }

    private fun names(): List<String> =
        InputDevice.getDeviceIds().toList()
            .mapNotNull { id -> InputDevice.getDevice(id)?.takeIf { isPad(it) } }
            .distinctBy { it.descriptor }
            .map { it.name }

    private fun push() = channel.invokeMethod("devices", names())

    override fun onInputDeviceAdded(deviceId: Int) = push()

    override fun onInputDeviceRemoved(deviceId: Int) {
        layouts.remove(deviceId)
        // Whatever was held on it is let go (the Dart side releases everything too).
        lastX = 0f
        lastY = 0f
        hatX = 0
        hatY = 0
        trigger[0] = false
        trigger[1] = false
        push()
    }

    override fun onInputDeviceChanged(deviceId: Int) {
        layouts.remove(deviceId)
        push()
    }

    /** Which axes carry the right stick and the triggers on one controller. */
    internal data class Layout(val stickX: Int, val stickY: Int, val left: Int?, val right: Int?)

    private val layouts = HashMap<Int, Layout>()

    /** Forwards stick, hat and triggers; never consumes the event (the left stick moves focus). */
    fun onMotion(event: MotionEvent) {
        if ((event.source and InputDevice.SOURCE_JOYSTICK) != InputDevice.SOURCE_JOYSTICK) return
        if (event.actionMasked != MotionEvent.ACTION_MOVE) return
        val device = event.device ?: return
        val layout = layouts.getOrPut(device.id) { layoutOf(device, event.source) }

        // Right stick.
        val x = event.getAxisValue(layout.stickX)
        val y = event.getAxisValue(layout.stickY)
        if (abs(x - lastX) >= 0.02f || abs(y - lastY) >= 0.02f) {
            lastX = x
            lastY = y
            channel.invokeMethod("stick", listOf(x.toDouble(), y.toDouble()))
        }

        // D-pad as hat axes.
        val hx = event.getAxisValue(MotionEvent.AXIS_HAT_X).roundToInt().coerceIn(-1, 1)
        val hy = event.getAxisValue(MotionEvent.AXIS_HAT_Y).roundToInt().coerceIn(-1, 1)
        if (hx != hatX || hy != hatY) {
            hatX = hx
            hatY = hy
            channel.invokeMethod("hat", listOf(hx, hy))
        }

        // L2 / R2 as analog triggers, 0..1, with hysteresis.
        for (side in 0..1) {
            val axis = (if (side == 0) layout.left else layout.right) ?: continue
            val range = device.getMotionRange(axis, event.source) ?: continue
            val span = range.max - range.min
            if (span <= 0f) continue
            val v = ((event.getAxisValue(axis) - range.min) / span).coerceIn(0f, 1f)
            val on = if (trigger[side]) v > 0.3f else v > 0.5f
            if (on != trigger[side]) {
                trigger[side] = on
                channel.invokeMethod("trigger", listOf(side, on))
            }
        }
    }

    private fun layoutOf(device: InputDevice, source: Int): Layout {
        fun has(axis: Int) = device.getMotionRange(axis, source) != null
        return when {
            // Android's key layout for Sony pads (and most others): stick Z / RZ, triggers
            // LTRIGGER / RTRIGGER (or BRAKE / GAS).
            has(MotionEvent.AXIS_LTRIGGER) || has(MotionEvent.AXIS_BRAKE) -> Layout(
                MotionEvent.AXIS_Z, MotionEvent.AXIS_RZ,
                if (has(MotionEvent.AXIS_LTRIGGER)) MotionEvent.AXIS_LTRIGGER else MotionEvent.AXIS_BRAKE,
                if (has(MotionEvent.AXIS_RTRIGGER)) MotionEvent.AXIS_RTRIGGER else MotionEvent.AXIS_GAS,
            )
            // No stick on Z: it is on RX / RY.
            !has(MotionEvent.AXIS_Z) -> Layout(MotionEvent.AXIS_RX, MotionEvent.AXIS_RY, null, null)
            // Linux hid-playstation without a key layout: stick RX / RY, triggers Z / RZ.
            device.name.contains("DualSense", true) && has(MotionEvent.AXIS_RX) ->
                Layout(MotionEvent.AXIS_RX, MotionEvent.AXIS_RY, MotionEvent.AXIS_Z, MotionEvent.AXIS_RZ)
            // The generic HID mapping (older kernels): stick Z / RZ, triggers RX / RY.
            else -> Layout(
                MotionEvent.AXIS_Z, MotionEvent.AXIS_RZ,
                if (has(MotionEvent.AXIS_RX)) MotionEvent.AXIS_RX else null,
                if (has(MotionEvent.AXIS_RY)) MotionEvent.AXIS_RY else null,
            )
        }
    }

    fun dispose() {
        inputManager.unregisterInputDeviceListener(this)
        channel.setMethodCallHandler(null)
    }

    companion object {
        const val CHANNEL = "dev.beamlak.flixquest/gamepad"
    }
}
