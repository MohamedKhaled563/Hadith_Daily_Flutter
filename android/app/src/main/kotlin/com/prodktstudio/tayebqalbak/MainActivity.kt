package com.prodktstudio.tayebqalbak

import com.ryanheise.audioservice.AudioServiceActivity

// AudioServiceActivity is a FlutterActivity that shares its engine with the
// audio service, so a hadith recording keeps playing with the screen off and
// can be paused from the lock screen (lib/data/services/hadith_audio.dart).
class MainActivity: AudioServiceActivity() {
}
