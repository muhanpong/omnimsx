package org.openmsx.mobile

import android.content.Intent
import android.os.Bundle
import androidx.activity.enableEdgeToEdge

class MainActivity : TauriActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    enableEdgeToEdge()
    super.onCreate(savedInstanceState)
    takeOpen(intent)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    takeOpen(intent)
  }

  /** A file from "open with"/share, waiting for the library page to start it. */
  private fun takeOpen(i: Intent?) {
    val rel = i?.getStringExtra("openRel") ?: return
    pendingOpen = rel to (i.getStringExtra("openKind") ?: "")
    i.removeExtra("openRel")
  }

  companion object {
    @JvmStatic @Volatile var pendingOpen: Pair<String, String>? = null
  }

  // Library screen: hide the Android bars only if the player asked for it
  // (설정 › 게임 화면 › 라이브러리에서도 숨기기).
  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus && SystemBars.read(this).launcher) SystemBars.apply(this, true)
  }
}
