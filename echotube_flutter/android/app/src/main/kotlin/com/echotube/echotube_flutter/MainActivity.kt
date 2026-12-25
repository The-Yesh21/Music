package com.echotube.echotube_flutter

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SleepMonitor.attach(applicationContext, flutterEngine)
        AudioPcmDecoderPlugin.attach(flutterEngine)
    }
}
