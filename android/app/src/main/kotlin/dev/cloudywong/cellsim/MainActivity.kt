package dev.cloudywong.cellsim

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.SoundPool
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 暴击音效的原生播放端（零第三方依赖）。
 *
 * 为什么不用插件（audioplayers 等）：
 *   audioplayers 的 Android 工程把 buildscript 钉在 AGP 7.3.1 + Kotlin 1.7.10，
 *   本机反复出现这些 Maven 构件下载后变成 NUL 字节（`Could not parse POM`），
 *   构建直接失败。而我们要的只是"播一个 260ms 的 wav"，用 SoundPool 十几行就够。
 *
 * 为什么用 SoundPool 而不是 MediaPlayer：
 *   暴击在一秒内可能连响多次，SoundPool 预解码进内存、播放零延迟；
 *   MediaPlayer 每次要 prepare，会明显延迟甚至漏拍。
 *
 * 资源来源：`assets/audio/crit.wav` 由 tools/gen_sfx.py 合成，
 *   res/raw/ 下是同一份文件的副本（SoundPool 用资源 id 加载最稳，
 *   走 flutter_assets 需要开 AssetFileDescriptor，wav 被 aapt 压缩时会失败）。
 */
class MainActivity : FlutterActivity() {

    private var soundPool: SoundPool? = null
    private var critId = 0
    private var unlockId = 0
    private var loaded = false
    private var bgm: MediaPlayer? = null

    /** 当前曲目名（对应 assets/audio/bgm/<track>.wav），null 表示还没放过。 */
    private var currentTrack: String? = null

    /** 淡入淡出的目标音量，换曲时不丢。 */
    private var targetVolume: Float = 0.28f

    /** 淡入用的主线程 Handler（Activity 销毁时清掉队列）。 */
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())

    /**
     * 把 [player] 的音量在 800ms 内线性推到 [to]（10 步），推完回调 [then]。
     *
     * 为什么不用 ValueAnimator：这里不需要取消、不需要插值器，10 次 postDelayed
     * 就够，也避免为一段淡入引入额外的动画依赖；换曲时旧 player 直接 release，
     * 残留的 Runnable 会在 isReleased 检查里自然退出。
     */
    private fun fadeTo(player: MediaPlayer, to: Float, then: (() -> Unit)? = null) {
        val from = targetVolume
        val steps = 10
        for (step in 1..steps) {
            handler.postDelayed({
                if (!player.isPlaying && to > 0f && step == 1) return@postDelayed
                val v = from + (to - from) * step / steps
                try {
                    player.setVolume(v, v)
                } catch (e: IllegalStateException) {
                    return@postDelayed
                }
                if (step == steps) then?.invoke()
            }, 80L * step)
        }
        targetVolume = to
    }

    /** 换到 [track]：旧曲渐出（200ms）后释放，新曲从 0 渐入。 */
    private fun switchTrack(track: String, volume: Float) {
        val old = bgm
        bgm = null
        if (old != null) {
            old.setVolume(0f, 0f)
            handler.postDelayed({
                try {
                    if (old.isPlaying) old.stop()
                } catch (_: IllegalStateException) {
                }
                old.release()
            }, 200)
        }
        val path = "flutter_assets/assets/audio/bgm/$track.wav"
        try {
            assets.openFd(path).use { afd ->
                bgm = MediaPlayer().apply {
                    setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                    isLooping = true
                    setVolume(0f, 0f)
                    prepare()
                    start()
                }
            }
            currentTrack = track
            targetVolume = 0f
            bgm?.let { fadeTo(it, volume) }
        } catch (e: Exception) {
            // 缺文件/解码失败：静默降级，下一首还能正常放。
            bgm = null
            currentTrack = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        soundPool = SoundPool.Builder()
            .setMaxStreams(4)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .build()
        soundPool?.setOnLoadCompleteListener { _, _, status ->
            loaded = status == 0
        }
        critId = soundPool?.load(this, R.raw.crit, 1) ?: 0
        // v1.13.9：解锁音另有音源（三声上行和弦），和暴击分开编号。
        unlockId = soundPool?.load(this, R.raw.unlock, 1) ?: 0

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "cellsim/sfx"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "crit" -> {
                    val volume = (call.argument<Double>("volume") ?: 0.55).toFloat()
                    if (loaded) {
                        soundPool?.play(critId, volume, volume, 1, 0, 1f)
                    }
                    result.success(null)
                }
                // v1.13.9：解锁节点 / 推进时代的确认音。
                "unlock" -> {
                    val volume = (call.argument<Double>("volume") ?: 0.6).toFloat()
                    if (loaded) {
                        soundPool?.play(unlockId, volume, volume, 1, 0, 1f)
                    }
                    result.success(null)
                }
                // v1.11：背景音乐循环播放。v1.13.10 起是**曲库**：
                // Dart 侧按时代挑曲目（lib/audio/bgm.dart），这里负责换曲与淡入淡出。
                "music" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val volume = (call.argument<Double>("volume") ?: 0.28).toFloat()
                    val track = call.argument<String>("track")
                    if (enabled) {
                        if (track != null && track != currentTrack) {
                            switchTrack(track, volume)
                        } else {
                            if (bgm == null && currentTrack != null) {
                                // 曾经播过又被暂停/释放，回到同一首
                                switchTrack(currentTrack!!, volume)
                            }
                            bgm?.let {
                                if (!it.isPlaying) it.start()
                                fadeTo(it, volume)
                            }
                        }
                    } else {
                        bgm?.let { fadeTo(it, 0f) { if (it.isPlaying) it.pause() } }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        bgm?.stop()
        bgm?.release()
        bgm = null
        currentTrack = null
        soundPool?.release()
        soundPool = null
        super.onDestroy()
    }
}
