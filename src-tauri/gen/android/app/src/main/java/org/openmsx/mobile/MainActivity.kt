package org.openmsx.mobile

import android.os.Bundle
import androidx.activity.enableEdgeToEdge

class MainActivity : TauriActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    enableEdgeToEdge()
    super.onCreate(savedInstanceState)
  }

  // Library screen: hide the Android bars only if the player asked for it
  // (설정 › 게임 화면 › 라이브러리에서도 숨기기).
  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus && SystemBars.read(this).launcher) SystemBars.apply(this, true)
  }
}
