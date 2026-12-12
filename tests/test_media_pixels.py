import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class MediaPixelTests(unittest.TestCase):
    def test_mismatched_effect_buffers(self):
        source = (ROOT / 'MidiVideoSyphonBeats/MediaBank.pde').read_text()
        def section(start, end):
            return source[source.index(start):source.index(end)]
        java = '''public class PixelHarness {
  final int RGB=1;
  class PImage {
    int width, height; int[] pixels;
    PImage(int w,int h) { width=w; height=h; pixels=new int[w*h]; }
    void loadPixels() {} void updatePixels() {}
    void resize(int w,int h) {
      int[] out=new int[w*h];
      for(int y=0;y<h;y++) for(int x=0;x<w;x++) out[y*w+x]=pixels[(y*height/h)*width+x*width/w];
      width=w; height=h; pixels=out;
    }
  }
  class PGraphics {
    int width=2,height=1; PImage img=new PImage(2,1);
    PImage get() { PImage p=new PImage(width,height); p.pixels=img.pixels.clone(); return p; }
    void beginDraw() {} void endDraw() {}
    void image(PImage p,int x,int y,int w,int h) {}
  }
  PImage createImage(int w,int h,int mode) { return new PImage(w,h); }
  float constrain(float n,float lo,float hi) { return Math.max(lo,Math.min(n,hi)); }
  int min(int a,int b) { return Math.min(a,b); }
  int color(int r,int g,int b) { return (r<<16)|(g<<8)|b; }
''' + section('PImage accumulate(', 'PImage bitShift(') + section('PImage blendImages(', 'PImage applyMemory(') + '''
  public static void main(String[] args) {
    PixelHarness h=new PixelHarness();
    PImage src=h.new PImage(4,2); PGraphics buf=h.new PGraphics();
    buf.img.pixels[0]=0x200000; buf.img.pixels[1]=0x600000;
    PImage out=args[0].equals("accumulate") ? h.accumulate(src,0.5f,buf) : h.feedback(src,0.5f,buf);
    if (out.width!=4 || out.height!=2 || out.pixels[0]!=0x100000 || out.pixels[3]!=0x300000 || out.pixels[7]!=0x300000)
      throw new AssertionError("effect must map full history image to full clip dimensions");
  }
}
'''
        java = re.sub(r'(?<![\w.])(\d+\.\d+)(?![\w.])', r'\1f', java)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'PixelHarness.java'
            path.write_text(java)
            compiled = subprocess.run(['javac', str(path)], capture_output=True, text=True)
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            for effect in ('accumulate', 'feedback'):
                with self.subTest(effect=effect):
                    result = subprocess.run(['java', '-cp', tmp, 'PixelHarness', effect], capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)

    def test_blackout_bypasses_render(self):
        sketch = (ROOT / 'MidiVideoSyphonBeats/MidiVideoSyphonBeats.pde').read_text()
        draw = sketch[sketch.index('void draw()'):sketch.index('void drawVariableLineTo(')]
        blackout = draw[draw.index('if (blackoutActive)'):draw.index('PImage frame = renderFrame();')]
        self.assertIn('renderBuffer.background(0)', blackout)
        self.assertIn('syphonServer.sendImage(renderBuffer.get())', blackout)
        self.assertIn('return;', blackout)


if __name__ == '__main__':
    unittest.main()
