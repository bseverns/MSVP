import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class MidiBlackoutTests(unittest.TestCase):
    def test_production_note_dispatch(self):
        sketch = (ROOT / 'MidiVideoSyphonBeats/MidiVideoSyphonBeats.pde').read_text()
        actions = (ROOT / 'MidiVideoSyphonBeats/ActionRouter.pde').read_text()
        notes = sketch[sketch.index('void noteOn('):sketch.index('void keyPressed()')]
        blackout = actions[actions.index('void setBlackout('):actions.index('float mapNormalizedParam(')]
        java = '''public class BlackoutHarness {
  boolean midiReady=true, rigTunedMode=false, blackoutActive=false;
  int sceneOn=0, sceneOff=0, sends=0, lastValue=-1;
  void sendOsc(String address, int value) { if (!address.equals("/msvp/state/blackout")) throw new AssertionError(address); sends++; lastValue=value; }
  void handleSceneNoteOn(int c,int p,int v) { sceneOn++; }
  void handleSceneNoteOff(int c,int p) { sceneOff++; }
  boolean selectClip(String id,boolean retrigger) { return true; }
  String nf(int n,int a,int b) { return ""+n; }
''' + notes + blackout + '''
  void check(boolean value,String message) { if (!value) throw new AssertionError(message); }
  void run() {
    for (int mode=0; mode<2; mode++) {
      rigTunedMode=mode==1; blackoutActive=false; sends=0; sceneOn=0; sceneOff=0;
      noteOn(9,63,127); check(blackoutActive && sends==1 && lastValue==1, "note-on sets blackout");
      noteOn(9,63,127); check(blackoutActive && sends==1, "repeated on remains latched");
      noteOff(9,63,0); check(!blackoutActive && sends==2 && lastValue==0 && sceneOff==0, "note-off explicitly clears blackout");
      noteOn(9,63,127); noteOn(9,63,0);
      check(!blackoutActive && sends==4 && lastValue==0, "zero-velocity note-on clears blackout");
      noteOff(9,63,0); check(!blackoutActive && sends==4, "repeated off stays off");
      noteOn(8,63,127); noteOff(8,63,0);
      check(!blackoutActive && sceneOn==1 && sceneOff==1, "other channel retains note dispatch");
      noteOn(9,60,127); noteOff(9,60,0);
      check(sceneOn==2 && sceneOff==2, "other notes retain scene dispatch");
      midiReady=false; noteOn(9,63,127); midiReady=true;
      check(!blackoutActive && sends==4, "unavailable MIDI cannot set blackout");
      setBlackout(true); noteOff(9,63,0);
      check(!blackoutActive, "MIDI off clears current OSC-set latch");
    }
  }
  public static void main(String[] args) { new BlackoutHarness().run(); }
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'BlackoutHarness.java'
            path.write_text(java)
            built = subprocess.run(['javac', str(path)], capture_output=True, text=True)
            self.assertEqual(built.returncode, 0, built.stderr)
            result = subprocess.run(['java', '-cp', tmp, 'BlackoutHarness'], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
