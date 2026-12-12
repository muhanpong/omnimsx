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
    if (i == null) return
    if (i.getBooleanExtra("pickMachine", false)) {
      pendingPick = (i.getStringExtra("pickRel") ?: "") to (i.getStringExtra("pickKind") ?: "")
      i.removeExtra("pickMachine")
      return
    }
    if (i.hasExtra("openList") || i.hasExtra("openRel")) pendingAsk = i.getBooleanExtra("askKeep", false)
    val list = i.getStringArrayExtra("openList")
    if (list != null) {
      val kinds = i.getStringArrayExtra("openKinds") ?: arrayOf()
      pendingOpen = list.mapIndexed { n, r -> r to (kinds.getOrNull(n) ?: "") }
      i.removeExtra("openList")
      return
    }
    val rel = i.getStringExtra("openRel") ?: return
    pendingOpen = listOf(rel to (i.getStringExtra("openKind") ?: ""))
    i.removeExtra("openRel")
  }

  companion object {
    /** Files from "open with"/share for the library page: one starts, several are listed. */
    @JvmStatic @Volatile var pendingOpen: List<Pair<String, String>>? = null
    /** Those files are played once (home/received/) and no choice is saved: ask whether to keep them. */
    @JvmStatic @Volatile var pendingAsk: Boolean = false
    /** 기종 바꾸기 from the game: (path or "", kind) whose machine to pick, then start. */
    @JvmStatic @Volatile var pendingPick: Pair<String, String>? = null
  }

  // Library screen: hide the Android bars only if the player asked for it
  // (설정 › 게임 화면 › 라이브러리에서도 숨기기).
  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    if (hasFocus && SystemBars.read(this).launcher) SystemBars.apply(this, true)
  }
}
