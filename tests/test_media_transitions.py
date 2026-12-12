import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'MidiVideoSyphonBeats/MediaBank.pde'


def section(source, start, end):
    return source[source.index(start):source.index(end)]


class MediaTransitionTests(unittest.TestCase):
    def test_media_status_is_reported_to_operator(self):
        sketch = (ROOT / 'MidiVideoSyphonBeats/MidiVideoSyphonBeats.pde').read_text()
        broadcast = section(sketch, 'void broadcastMediaState()', 'void updateVideoStatus()')
        self.assertIn('+ "|" + mediaStatus', broadcast)
        self.assertIn('sendOsc("/msvp/state/media/status", mediaStatus)', broadcast)

    def test_real_media_methods(self):
        source = SOURCE.read_text()
        java = '''import java.util.*;
public class MediaHarness {
  class PImage {}
  PImage blackFrame=new PImage(), fxHoldFrame=new PImage(); boolean fxActive=true, fxHold=true;
  String fxType="feedback"; float fxStrength=0.5f; int fxSeed=1;
  PImage blackImage() { return blackFrame; }
  PImage applyEffect(String t,PImage p,float s,int seed) { return p; }
  PImage applyMemory(PImage p) { return p; }
  int openMovies=0, peakMovies=0; boolean failNextPlay=false;
  class Movie {
    float pos, rate=1; boolean playing; boolean disposed; boolean nativeLoop; float length=10;
    Movie(Object parent, String file) { openMovies++; peakMovies=Math.max(peakMovies,openMovies); }
    void loop() { playing=true; nativeLoop=true; } void play() { if (failNextPlay) { failNextPlay=false; throw new RuntimeException("decoder"); } playing=true; }
    void pause() { playing=false; } void dispose() { if (!disposed) openMovies--; disposed=true; }
    void speed(float x) { rate=x; } void jump(float x) { pos=x; }
    float time() { return pos; } float duration() { return length; }
    PImage get() { return new PImage(); }
  }
  ClipDef[] mediaClips = new ClipDef[0]; ClipDef activeClip;
  ArrayList<ClipDef> loadedClips = new ArrayList<ClipDef>();
  int maxPreloadedClips=1; boolean clockQuantizedLaunch=true, clockQuantizedLoop=true;
  boolean midiReady=true, isPlaying=true, transportStale=false; long beatCount=5, mediaBeatSerial=0, lastTickTimeMs=100, lastBeatTimeMs=-1;
  int tickCounter=0, ticksPerBeat=24; float bpm=100, bpmSmoothing=0.5f;
  float lerp(float a,float b,float t) { return a+(b-a)*t; }
  int clockDropoutMs=750; long time=100; String mediaStatus=""; boolean mediaBankReady=false;
  int millis() { return (int)time; }
  String dataPath(String s) { return s; }
  float min(float a,float b) { return Math.min(a,b); }
  float constrain(float x,float a,float b) { return Math.max(a,Math.min(x,b)); }
  float map(float x,float a,float b,float c,float d) { return c+(x-a)*(d-c)/(b-a); }
  String nf(float n,int a,int b) { return ""+n; }
''' + section(source, 'class ClipDef {', 'ClipDef[] mediaClips') + section(source, 'void loadFallbackClip(', 'boolean mbSafeFile(') + section(source, 'boolean loadClip(', 'PImage blackImage()') + section((ROOT / 'MidiVideoSyphonBeats/MidiVideoSyphonBeats.pde').read_text(), 'void rawMidi(', '// Generic MIDI CC mappings') + '''
  void check(boolean b, String msg) { if (!b) throw new AssertionError(msg); }
  ClipDef clip(String id) { ClipDef c=new ClipDef(); c.id=id; c.file="."; c.loopStart=1; c.loopEnd=3; return c; }
  void run() {
    ClipDef a=clip("a"), b=clip("b"); mediaClips=new ClipDef[]{a,b}; activeClip=a;
    check(loadClip(a), "load a");
    failNextPlay=true; check(!selectClip("b", true), "failed decoder rejected");
    check(fxHold && fxHoldFrame!=null, "failed retrigger selection keeps held effect");
    check(activeClip==a && a.available && a.movie!=null && openMovies==1, "restore active clip after failed replacement");
    check(!a.movie.nativeLoop, "native loop must not override loop-off");
    check(selectClip("b"), "select b");
    check(fxHold && fxHoldFrame!=null, "ordinary selection preserves held effect");
    check(b.movie != null && !b.movie.disposed && b.loaded, "selected clip must survive eviction");
    check(loadedClips.size() == 1 && peakMovies <= maxPreloadedClips, "cache bound during selection");
    updateMediaClock();
    check(b.pendingLaunch && !b.movie.playing, "launch must await subsequent beat without playing");
    check(getActiveFrame()==null, "pending launch must not reveal new frame");
    check(renderFrame()==blackFrame, "pending launch is black even with held effects");
    setClipFrozen(true); check(getActiveFrame()==null, "freezing a pending launch must not reveal new frame"); setClipFrozen(false);
    check(b.pendingLaunch && !b.movie.playing, "unfreeze must preserve pending launch pause");
    rawMidi(new byte[]{(byte)0xFA}); updateMediaClock();
    check(b.pendingLaunch, "start is not a beat");
    rawMidi(new byte[]{(byte)0xF2, 24, 0}); updateMediaClock();
    check(b.pendingLaunch, "song position is not a beat");
    for (int i=0; i<24; i++) rawMidi(new byte[]{(byte)0xF8});
    updateMediaClock();
    check(!b.pendingLaunch && b.movie.pos==1, "launch on next beat");
    check(getActiveFrame()!=null, "launched clip is visible");
    retriggerClip(); updateMediaClock(); check(b.pendingLaunch, "retrigger awaits next beat");
    check(!fxHold && fxHoldFrame==null && fxActive && fxType.equals("feedback"), "retrigger releases hold but preserves other effect");
    check(renderFrame()==blackFrame, "retrigger remains black until launch");
    time=1000; updateMediaClock(); check(!b.pendingLaunch, "stale clock falls back immediately");
    check(renderFrame()!=blackFrame && renderFrame()!=fxHoldFrame, "launched clip is not hidden by hold");
    isPlaying=false; retriggerClip(); updateMediaClock(); check(!b.pendingLaunch, "stopped clock falls back");
    b.direction=-1; retriggerClip(); updateMediaClock(); check(b.movie.pos==3 && b.movie.rate<0, "reverse retriggers at end");
    b.movie.pos=1; updateMediaClock(); check(b.movie.pos==3, "reverse loops at start");
    isPlaying=true; time=100; lastTickTimeMs=100; b.movie.pos=1;
    updateMediaClock(); check(b.pendingLoop && !b.movie.playing, "loop waits paused");
    setClipLoop(false); updateMediaClock(); check(!b.pendingLoop && b.movie.playing, "disabling pending loop resumes");
    check(!selectClip(""), "empty selection is ignored");
    check(!mediaStatus.startsWith("UNKNOWN CLIP"), "empty selection is not an error");
    rawMidi(new byte[]{(byte)0xFA});
    rawMidi(new byte[]{(byte)0xF2, 1, 0});
    retriggerClip();
    for (int i=0; i<17; i++) rawMidi(new byte[]{(byte)0xF8});
    updateMediaClock(); check(b.pendingLaunch, "SPP preserves sixteenth-note phase before beat");
    rawMidi(new byte[]{(byte)0xF8}); updateMediaClock();
    check(!b.pendingLaunch, "SPP beat arrives after remaining 18 ticks");
    rawMidi(new byte[]{(byte)0xFA}); bpm=100;
    for (int beat=0; beat<2; beat++) for (int i=0; i<24; i++) {
      time+=40; rawMidi(new byte[]{(byte)0xF8});
    }
    check(bpm<90, "slow live clock updates BPM");
    float before=bpm; time+=clockDropoutMs+1;
    for (int i=0; i<24; i++) { time+=40; rawMidi(new byte[]{(byte)0xF8}); }
    check(bpm==before, "dropout interval must not skew BPM");
    fxHold=true; fxHoldFrame=new PImage();
    check(selectClip("b", true) && !fxHold && fxHoldFrame==null, "same clip note retriggers and releases hold");
    fxHold=true; fxHoldFrame=new PImage();
    check(selectClip("a", true) && !fxHold && fxHoldFrame==null, "different clip note retriggers and releases hold");
  }
  public static void main(String[] args) { new MediaHarness().run(); }
}
'''
        java = re.sub(r'(?<![\w.])(\d+\.\d+)(?![\w.])', r'\1f', java)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'MediaHarness.java'
            path.write_text(java)
            compiled = subprocess.run(['javac', str(path)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run(['java', '-cp', tmp, 'MediaHarness'], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
