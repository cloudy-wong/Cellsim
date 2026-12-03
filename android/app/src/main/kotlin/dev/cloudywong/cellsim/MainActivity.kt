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
    private var loaded = false
    private var bgm: MediaPlayer? = null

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
                // v1.11：程序合成的古典风格背景音乐，循环播放。
                // v1.13：音源改为 Flutter 资源（assets/audio/bgm.wav），
                // 与 Windows/Linux 共用同一份文件，避免 APK 里放两份 2.6MB。
                "music" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val volume = (call.argument<Double>("volume") ?: 0.28).toFloat()
                    if (enabled) {
                        if (bgm == null) {
                            try {
                                assets.openFd("flutter_assets/assets/audio/bgm.wav").use { afd ->
                                    bgm = MediaPlayer().apply {
                                        setDataSource(
                                            afd.fileDescriptor,
                                            afd.startOffset,
                                            afd.length
                                        )
                                        isLooping = true
                                        setVolume(volume, volume)
                                        prepare()
                                        start()
                                    }
                                }
                            } catch (e: Exception) {
                                bgm = null
                            }
                        }
                        if (bgm?.isPlaying == false) bgm?.start()
                    } else {
                        if (bgm?.isPlaying == true) bgm?.pause()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        bgm?.stop()
        bgm?.release()
        bgm = null
        soundPool?.release()
        soundPool = null
        super.onDestroy()
    }
}
