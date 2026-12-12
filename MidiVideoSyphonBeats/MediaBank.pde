// H.E.A.T. media bank: manifest-driven local clips, bounded preload, freeze/retrigger.
//
// MSVP remains a clock follower. This file never creates or sends MIDI clock.
// Missing or invalid media is reported in the operator HUD; Syphon still receives
// a clean frame (black when no valid clip is available).

class ClipDef {
  String id = "";
  String file = "";
  String label = "";
  String status = "idle";
  float loopStart = 0;
  float loopEnd = 2;
  float defaultSpeed = 1;
  float speedMin = 0.25;
  float speedMax = 2;
  int direction = 1;
  int seed = 1;
  float duration = 0;
  boolean loopEnabled = true;
  Movie movie = null;
  boolean loaded = false;
  boolean available = false;
  boolean frozen = false;
  float speedMultiplier = 1;
  PImage heldFrame = null;
  boolean pendingLaunch = false;
  boolean pendingLoop = false;
  long lastBeat = -1;
}

ClipDef[] mediaClips = new ClipDef[0];
ClipDef activeClip = null;
ArrayList<ClipDef> loadedClips = new ArrayList<ClipDef>();
String mediaStatus = "media bank not loaded";
boolean mediaBankReady = false;
float renderWidth = 1280;
float renderHeight = 720;
int maxPreloadedClips = 2;
boolean clockQuantizedLaunch = true;
boolean clockQuantizedLoop = true;
PGraphics renderBuffer;
float analysisDepth = 0;

VisualMemory visualMemory = new VisualMemory();
float frZoneEnergy = 0;
boolean manualOverrideActive = false;

// New effect engine (common id/strength/seed interface). fxHoldFrame implements frame hold.
String fxType = "none";
float fxStrength = 0.5;
int fxSeed = 1;
boolean fxActive = false;
boolean fxHold = false;
PImage fxHoldFrame = null;
PGraphics accumulateBuffer;
PGraphics feedbackBuffer;

void loadMediaBank() {
  mediaClips = new ClipDef[0];
  activeClip = null;
  loadedClips.clear();
  mediaBankReady = false;
  mediaStatus = "";

  JSONObject root = null;
  try {
    root = loadJSONObject("heat/media_bank.json");
  } catch (Throwable e) {
    mediaStatus = "MEDIA BANK ERROR: " + e.getMessage();
  }

  if (root == null) {
    loadFallbackClip("builtin_video", "video.mp4", "Built-in sample", 0, 2, 1, 1, 1);
    return;
  }

  renderWidth = constrain(mbFloat(root, "renderWidth", 1280), 320, 3840);
  renderHeight = constrain(mbFloat(root, "renderHeight", 720), 240, 2160);
  maxPreloadedClips = constrain(mbInt(root, "maxPreloadedClips", 2), 1, 4);
  clockQuantizedLaunch = mbBoolean(root, "clockQuantizedLaunch", true);
  clockQuantizedLoop = mbBoolean(root, "clockQuantizedLoop", true);

  JSONArray arr = root.getJSONArray("clips");
  if (arr == null || arr.size() == 0) {
    loadFallbackClip("builtin_video", "video.mp4", "Built-in sample", 0, 2, 1, 1, 1);
    return;
  }

  ClipDef[] parsed = new ClipDef[arr.size()];
  int count = 0;
  for (int i = 0; i < arr.size(); i++) {
    JSONObject o = arr.getJSONObject(i);
    if (o == null) continue;
    String id = mbString(o, "id", "");
    String file = mbString(o, "file", "");
    if (id.length() == 0 || file.length() == 0 || !mbSafeFile(file)) {
      mediaStatus += "skipped invalid clip entry; ";
      continue;
    }
    boolean duplicate = false;
    for (int j = 0; j < count; j++) {
      if (parsed[j].id.equals(id)) { duplicate = true; break; }
    }
    if (duplicate) {
      mediaStatus += "duplicate clip id " + id + "; ";
      continue;
    }

    ClipDef c = new ClipDef();
    c.id = id;
    c.file = file;
    c.label = mbString(o, "label", id);
    c.loopStart = mbFloat(o, "loopStartSec", 0);
    c.loopEnd = mbFloat(o, "loopEndSec", 2);
    if (c.loopEnd <= c.loopStart) c.loopEnd = c.loopStart + 1;
    c.speedMin = constrain(mbFloat(o, "speedMin", 0.25), 0.05, 4);
    c.speedMax = constrain(mbFloat(o, "speedMax", 2), 0.05, 4);
    if (c.speedMax < c.speedMin) {
      float t = c.speedMin;
      c.speedMin = c.speedMax;
      c.speedMax = t;
    }
    c.defaultSpeed = constrain(mbFloat(o, "defaultSpeed", 1), c.speedMin, c.speedMax);
    c.direction = mbInt(o, "direction", 1) < 0 ? -1 : 1;
    c.seed = mbInt(o, "seed", i + 1);
    c.loopEnabled = mbBoolean(o, "loopEnabled", true);
    parsed[count++] = c;
  }

  if (count == 0) {
    loadFallbackClip("builtin_video", "video.mp4", "Built-in sample", 0, 2, 1, 1, 1);
    return;
  }

  ClipDef[] clean = new ClipDef[count];
  System.arraycopy(parsed, 0, clean, 0, count);
  mediaClips = clean;

  String defaultId = mbString(root, "defaultClipId", "");
  ClipDef defaultClip = null;
  for (ClipDef c : mediaClips) {
    if (c.id.equals(defaultId)) { defaultClip = c; break; }
  }
  if (defaultClip == null) defaultClip = mediaClips[0];

  activeClip = defaultClip;
  if (loadClip(activeClip)) {
    mediaBankReady = true;
    mediaStatus = "MEDIA BANK OK: " + activeClip.id + " (" + mediaClips.length + " clips)";
  } else {
    // Try the first usable clip, then a black safe frame if none load.
    ClipDef fallback = null;
    for (ClipDef c : mediaClips) {
      if (loadClip(c)) { fallback = c; break; }
    }
    if (fallback != null) {
      activeClip = fallback;
      mediaBankReady = true;
      mediaStatus = "DEFAULT UNUSABLE; USING " + fallback.id + ": " + fallback.status;
    } else {
      mediaBankReady = true;
      mediaStatus = "NO LOADABLE CLIP; BLACK SAFE OUTPUT: " + mediaStatus;
    }
  }
  preloadNeighbors();
}

void loadFallbackClip(String id, String file, String label, float loopStart, float loopEnd, int direction, int seed, float speed) {
  ClipDef c = new ClipDef();
  c.id = id;
  c.file = file;
  c.label = label;
  c.loopStart = loopStart;
  c.loopEnd = loopEnd;
  c.direction = direction;
  c.seed = seed;
  c.defaultSpeed = speed;
  c.speedMin = 0.25;
  c.speedMax = 2;
  mediaClips = new ClipDef[]{c};
  activeClip = c;
  if (loadClip(c)) {
    mediaBankReady = true;
    mediaStatus = "FALLBACK CLIP: " + id + " (" + c.status + ")";
  } else {
    mediaBankReady = true;
    mediaStatus = "FALLBACK UNUSABLE: " + id + " — " + c.status;
  }
}

boolean mbSafeFile(String file) {
  if (file == null || file.length() == 0) return false;
  if (file.startsWith("/")) return false;
  if (file.indexOf("..") >= 0) return false;
  if (file.indexOf("\\") >= 0) return false;
  return true;
}

String mbString(JSONObject o, String key, String fallback) {
  if (o == null || key == null || !o.hasKey(key)) return fallback;
  String value = "";
  try { value = o.getString(key); } catch (Throwable e) { value = ""; }
  return value == null ? fallback : value.trim();
}

float mbFloat(JSONObject o, String key, float fallback) {
  if (o == null || key == null || !o.hasKey(key)) return fallback;
  try { return o.getFloat(key); } catch (Throwable e) { return fallback; }
}

int mbInt(JSONObject o, String key, int fallback) {
  if (o == null || key == null || !o.hasKey(key)) return fallback;
  try { return o.getInt(key); } catch (Throwable e) { return fallback; }
}

boolean mbBoolean(JSONObject o, String key, boolean fallback) {
  if (o == null || key == null || !o.hasKey(key)) return fallback;
  try { return o.getBoolean(key); } catch (Throwable e) { return fallback; }
}

boolean loadClip(ClipDef c) {
  if (c == null) return false;
  if (c.movie != null) {
    c.loaded = true;
    c.available = true;
    c.status = "ready";
    return true;
  }
  java.io.File f = new java.io.File(dataPath(c.file));
  if (!f.exists()) {
    c.status = "missing";
    c.available = false;
    return false;
  }
  // ponytail: at capacity evict an inactive decoder first; capacity one must
  // release the active decoder before opening a replacement.
  while (loadedClips.size() >= maxPreloadedClips) {
    ClipDef victim = loadedClips.get(0);
    for (ClipDef candidate : loadedClips) {
      if (candidate != activeClip) { victim = candidate; break; }
    }
    if (victim.movie != null) victim.movie.dispose();
    victim.movie = null;
    victim.loaded = false;
    victim.available = false;
    loadedClips.remove(victim);
  }
  Movie m = null;
  try {
    m = new Movie(this, c.file);
    m.play();
    c.movie = m;
    c.loaded = true;
    c.available = true;
    c.status = "ready";
    float d = m.duration();
    c.duration = d;
    if (d > 0) {
      if (c.loopStart < 0) c.loopStart = 0;
      if (c.loopEnd > d) c.loopEnd = d;
      if (c.loopEnd <= c.loopStart) c.loopEnd = min(d, c.loopStart + 0.5);
    }
    loadedClips.add(c);
    return true;
  } catch (Throwable e) {
    if (m != null) m.dispose();
    c.movie = null;
    c.loaded = false;
    c.status = "load failed: " + e.getMessage();
    c.available = false;
    return false;
  }
}

void trimLoadedClips() {
  if (loadedClips.size() <= maxPreloadedClips) return;
  for (int i = 0; i < loadedClips.size() && loadedClips.size() > maxPreloadedClips; ) {
    ClipDef c = loadedClips.get(i);
    if (c == activeClip) { i++; continue; }
    if (c.movie != null) c.movie.dispose();
    c.movie = null;
    c.loaded = false;
    c.available = false;
    loadedClips.remove(i);
  }
}

void preloadNeighbors() {
  if (activeClip == null) return;
  int guard = 0;
  while (loadedClips.size() < maxPreloadedClips && guard < mediaClips.length * 2 + 4) {
    ClipDef next = findClipAfter(activeClip.id);
    if (next == null || next == activeClip) break;
    if (next.movie != null) break;
    if (!loadClip(next)) break;
    guard++;
  }
}

ClipDef findClip(String id) {
  for (ClipDef c : mediaClips) if (c.id.equals(id)) return c;
  return null;
}

ClipDef findClipAfter(String id) {
  int start = 0;
  for (int i = 0; i < mediaClips.length; i++) {
    if (mediaClips[i].id.equals(id)) { start = i + 1; break; }
  }
  for (int i = start; i < mediaClips.length; i++) {
    if (mediaClips[i] != activeClip) return mediaClips[i];
  }
  return null;
}

boolean selectClip(String id) {
  return selectClip(id, false);
}

boolean selectClip(String id, boolean retrigger) {
  if (id == null || id.length() == 0) return false;
  ClipDef c = findClip(id);
  if (c == null) {
    mediaStatus = "UNKNOWN CLIP: " + id;
    return false;
  }
  if (c == activeClip) {
    if (retrigger) retriggerClip();
    else mediaStatus = "ACTIVE CLIP: " + id;
    return true;
  }
  if (!loadClip(c)) {
    if (activeClip != null && activeClip.movie == null && loadClip(activeClip)) {
      activeClip.movie.speed(activeClip.speedMultiplier * activeClip.direction);
      if (activeClip.frozen || activeClip.pendingLaunch || activeClip.pendingLoop) activeClip.movie.pause();
    }
    mediaStatus = "CANNOT LOAD CLIP " + id + ": " + c.status;
    return false;
  }
  if (retrigger) {
    fxHold = false;
    fxHoldFrame = null;
  }
  activeClip = c;
  trimLoadedClips();
  activeClip.frozen = false;
  activeClip.heldFrame = null;
  activeClip.speedMultiplier = activeClip.defaultSpeed;
  activeClip.pendingLaunch = true;
  activeClip.movie.pause();
  activeClip.pendingLoop = false;
  activeClip.lastBeat = mediaBeatSerial;
  mediaStatus = "CLIP: " + c.id + " — " + c.label;
  preloadNeighbors();
  return true;
}

void retriggerClip() {
  if (activeClip == null) return;
  if (!loadClip(activeClip)) {
    mediaStatus = "RETRIGGER FAILED: " + activeClip.id + " — " + activeClip.status;
    return;
  }
  fxHold = false;
  fxHoldFrame = null;
  activeClip.frozen = false;
  activeClip.heldFrame = null;
  activeClip.pendingLaunch = true;
  activeClip.movie.pause();
  activeClip.pendingLoop = false;
  activeClip.lastBeat = mediaBeatSerial;
  mediaStatus = "RETRIGGER: " + activeClip.id;
}

void setClipFrozen(boolean frozen) {
  if (activeClip == null) return;
  if (!loadClip(activeClip)) return;
  activeClip.frozen = frozen;
  if (frozen) {
    activeClip.heldFrame = activeClip.movie.get();
    if (activeClip.movie != null) activeClip.movie.pause();
  } else {
    if (activeClip.movie != null && !activeClip.pendingLaunch && !activeClip.pendingLoop) activeClip.movie.play();
    activeClip.heldFrame = null;
  }
  mediaStatus = (frozen ? "FROZEN: " : "PLAYING: ") + activeClip.id;
}

void setClipSpeed(float normalized) {
  if (activeClip == null) return;
  float s = map(constrain(normalized, 0, 1), 0, 1, activeClip.speedMin, activeClip.speedMax);
  activeClip.speedMultiplier = s;
  if (activeClip.movie != null) activeClip.movie.speed(s * activeClip.direction);
  mediaStatus = "SPEED: " + nf(s, 0, 2) + "x";
}

void setClipDirection(int direction) {
  if (activeClip == null) return;
  activeClip.direction = direction < 0 ? -1 : 1;
  if (activeClip.movie != null) activeClip.movie.speed(activeClip.speedMultiplier * activeClip.direction);
  mediaStatus = "DIRECTION: " + (activeClip.direction < 0 ? "reverse" : "forward");
}

void setClipLoop(boolean enabled) {
  if (activeClip == null) return;
  activeClip.loopEnabled = enabled;
  if (!enabled && activeClip.pendingLoop) {
    activeClip.pendingLoop = false;
    if (!activeClip.frozen && activeClip.movie != null) activeClip.movie.play();
  }
  mediaStatus = "LOOP: " + (enabled ? "on" : "off");
}

void updateMediaClock() {
  if (activeClip == null || !activeClip.available || activeClip.frozen || activeClip.movie == null) return;
  if (activeClip.duration <= 0) activeClip.duration = activeClip.movie.duration();
  if (activeClip.duration <= 0) return;
  long age = (long) millis() - lastTickTimeMs;
  boolean clockLive = midiReady && isPlaying && lastTickTimeMs >= 0 && age >= 0 && age <= clockDropoutMs;
  if (activeClip.pendingLaunch) {
    if (!clockQuantizedLaunch || !clockLive || activeClip.lastBeat != mediaBeatSerial) {
      activeClip.movie.jump(activeClip.direction < 0 ? activeClip.loopEnd : activeClip.loopStart);
      activeClip.movie.speed(activeClip.speedMultiplier * activeClip.direction);
      activeClip.movie.play();
      activeClip.pendingLaunch = false;
      mediaStatus = "LAUNCH: " + activeClip.id;
    }
    return;
  }
  float now = activeClip.movie.time();
  boolean boundary = activeClip.direction < 0 ? now <= activeClip.loopStart : now >= activeClip.loopEnd;
  if (!activeClip.loopEnabled) { activeClip.pendingLoop = false; return; }
  if (boundary && !activeClip.pendingLoop) {
    activeClip.pendingLoop = true;
    activeClip.lastBeat = mediaBeatSerial;
    activeClip.movie.pause();
  }
  if (activeClip.pendingLoop && (!clockQuantizedLoop || !clockLive || activeClip.lastBeat != mediaBeatSerial)) {
    activeClip.movie.jump(activeClip.direction < 0 ? activeClip.loopEnd : activeClip.loopStart);
    activeClip.movie.speed(activeClip.speedMultiplier * activeClip.direction);
    activeClip.movie.play();
    activeClip.pendingLoop = false;
    mediaStatus = "LOOP: " + activeClip.id;
  }
}

PImage getActiveFrame() {
  // ponytail: pending launches use a deterministic black frame until the beat.
  if (activeClip == null || !activeClip.available || activeClip.pendingLaunch) return null;
  if (activeClip.frozen) {
    if (activeClip.heldFrame != null) return activeClip.heldFrame;
    if (activeClip.movie != null) return activeClip.movie.get();
    return null;
  }
  if (activeClip.movie != null) return activeClip.movie.get();
  return null;
}

PImage renderFrame() {
  PImage src = getActiveFrame();
  if (src == null) return blackImage();

  PImage working = src;
  if (fxActive && fxType != null && !fxType.equals("none")) {
    working = applyEffect(fxType, working, fxStrength, fxSeed);
  }
  working = applyMemory(working);
  if (fxHold && fxHoldFrame != null) return fxHoldFrame;
  return working;
}

PImage blackImage() {
  PImage img = createImage(max(2, renderBufferWidth()), max(2, renderBufferHeight()), RGB);
  img.loadPixels();
  for (int i = 0; i < img.pixels.length; i++) img.pixels[i] = color(0);
  img.updatePixels();
  return img;
}

int renderBufferWidth() {
  return max(2, (int) renderWidth);
}

int renderBufferHeight() {
  return max(2, (int) renderHeight);
}

PImage applyEffect(String type, PImage src, float strength, int seed) {
  if (src == null) return null;
  float s = constrain(strength, 0, 1);
  if (type.equals("rgb_displace")) return rgbDisplace(src, s, seed);
  if (type.equals("scanline_tear")) return scanlineTear(src, s, seed);
  if (type.equals("accumulate")) return accumulate(src, constrain(s, 0, 0.9), accumulateBuffer);
  if (type.equals("bit_shift")) return bitShift(src, s, seed);
  if (type.equals("feedback")) return feedback(src, constrain(s, 0, 0.9), feedbackBuffer);
  if (type.equals("hold")) return fxHoldFrame != null ? fxHoldFrame : src;
  return src;
}

PImage rgbDisplace(PImage src, float amount, int seed) {
  PImage dst = createImage(src.width, src.height, RGB);
  src.loadPixels();
  dst.loadPixels();
  int dx = int(amount * 24);
  if (dx == 0) dx = 1;
  for (int y = 0; y < src.height; y++) {
    int row = y * src.width;
    for (int x = 0; x < src.width; x++) {
      int xr = constrain(x + dx, 0, src.width - 1);
      int xb = constrain(x - dx, 0, src.width - 1);
      int cr = src.pixels[row + xr];
      int cb = src.pixels[row + xb];
      int r = (cr >> 16) & 0xFF;
      int g = (cr >> 8) & 0xFF;
      int b = cb & 0xFF;
      dst.pixels[row + x] = color(r, g, b);
    }
  }
  dst.updatePixels();
  return dst;
}

PImage scanlineTear(PImage src, float amount, int seed) {
  PImage dst = createImage(src.width, src.height, RGB);
  src.loadPixels();
  dst.loadPixels();
  int tearRows = max(1, int(src.height * amount * 0.35));
  for (int y = 0; y < src.height; y++) {
    int offset = 0;
    if (y % 2 == 0 && (noise(seed, y * 0.17) > 0.45 || y < tearRows)) {
      offset = int((noise(seed + 17, y * 0.11) - 0.5) * 2 * amount * 120);
    }
    offset = constrain(offset, -src.width / 2, src.width / 2);
    int row = y * src.width;
    for (int x = 0; x < src.width; x++) {
      int sx = constrain(x + offset, 0, src.width - 1);
      dst.pixels[row + x] = src.pixels[row + sx];
    }
  }
  dst.updatePixels();
  return dst;
}

PImage accumulate(PImage src, float amount, PGraphics buffer) {
  if (buffer == null || src == null) return src;
  PImage prev = buffer.get();
  if (prev.width != src.width || prev.height != src.height) prev.resize(src.width, src.height);
  PImage out = blendImages(src, prev, amount, 1 - amount);
  buffer.beginDraw();
  buffer.image(out, 0, 0, buffer.width, buffer.height);
  buffer.endDraw();
  return out;
}

PImage feedback(PImage src, float gain, PGraphics buffer) {
  if (buffer == null || src == null) return src;
  PImage prev = buffer.get();
  if (prev.width != src.width || prev.height != src.height) prev.resize(src.width, src.height);
  PImage out = addImages(src, prev, gain);
  buffer.beginDraw();
  buffer.image(out, 0, 0, buffer.width, buffer.height);
  buffer.endDraw();
  return out;
}

PImage bitShift(PImage src, float amount, int seed) {
  PImage dst = createImage(src.width, src.height, RGB);
  src.loadPixels();
  dst.loadPixels();
  int shift = int(constrain(amount, 0, 1) * 7);
  for (int i = 0; i < src.pixels.length; i++) {
    int c = src.pixels[i];
    int r = (c >> 16) & 0xFF;
    int g = (c >> 8) & 0xFF;
    int b = c & 0xFF;
    int gray = (r * 299 + g * 587 + b * 114) / 1000;
    if (gray < 32) {
      dst.pixels[i] = color(0, 0, 0);
    } else {
      int sr = (r >> shift) << shift;
      int sg = (g >> shift) << shift;
      int sb = (b >> shift) << shift;
      dst.pixels[i] = color(sr, sg, sb);
    }
  }
  dst.updatePixels();
  return dst;
}

PImage blendImages(PImage a, PImage b, float amountA, float amountB) {
  PImage dst = createImage(a.width, a.height, RGB);
  a.loadPixels();
  b.loadPixels();
  dst.loadPixels();
  float ta = constrain(amountA, 0, 1);
  float tb = constrain(amountB, 0, 1);
  float sum = ta + tb;
  if (sum <= 0) return dst;
  ta /= sum;
  tb /= sum;
  for (int i = 0; i < a.pixels.length; i++) {
    int ca = a.pixels[i];
    int cb = b.pixels[i];
    int r = (int)((((ca >> 16) & 0xFF) * ta + ((cb >> 16) & 0xFF) * tb));
    int g = (int)((((ca >> 8) & 0xFF) * ta + ((cb >> 8) & 0xFF) * tb));
    int bl = (int)(((ca & 0xFF) * ta + (cb & 0xFF) * tb));
    dst.pixels[i] = color(r, g, bl);
  }
  dst.updatePixels();
  return dst;
}

PImage addImages(PImage a, PImage b, float gain) {
  PImage dst = createImage(a.width, a.height, RGB);
  a.loadPixels();
  b.loadPixels();
  dst.loadPixels();
  float g = constrain(gain, 0, 0.9);
  for (int i = 0; i < a.pixels.length; i++) {
    int ca = a.pixels[i];
    int cb = b.pixels[i];
    int r = min(255, (int)(((ca >> 16) & 0xFF) + ((cb >> 16) & 0xFF) * g));
    int gg = min(255, (int)(((ca >> 8) & 0xFF) + ((cb >> 8) & 0xFF) * g));
    int bl = min(255, (int)((ca & 0xFF) + (cb & 0xFF) * g));
    dst.pixels[i] = color(r, gg, bl);
  }
  dst.updatePixels();
  return dst;
}

PImage applyMemory(PImage src) {
  if (src == null) return null;
  if (manualOverrideActive) return src;
  float damp = 1 - visualMemory.recovery * 0.5;
  if (visualMemory.damage < 0.01 && visualMemory.residue < 0.01 && visualMemory.pressure < 0.01) return src;
  PImage out = src;
  if (visualMemory.damage > 0.01) {
    out = rgbDisplace(out, (0.08 + 0.82 * visualMemory.damage) * damp, 9001);
  }
  if (visualMemory.pressure > 0.01) {
    out = scanlineTear(out, (0.08 + 0.82 * visualMemory.pressure) * damp, 9002);
  }
  if (visualMemory.residue > 0.01) {
    out = accumulate(out, constrain(0.08 + 0.72 * visualMemory.residue, 0, 0.9), accumulateBuffer);
  }
  return out;
}

void setMemory(String name, float value) {
  visualMemory.set(name, value);
}

void resetMemory(String name) {
  visualMemory.reset(name);
}

class VisualMemory {
  float damage = 0;
  float residue = 0;
  float pressure = 0;
  float recovery = 0;

  void set(String name, float value) {
    float v = constrain(value, 0, 1);
    if (name.equals("damage")) damage = v;
    else if (name.equals("residue")) residue = v;
    else if (name.equals("pressure")) pressure = v;
    else if (name.equals("recovery")) recovery = v;
  }

  void reset(String name) {
    if (name == null || name.equals("all")) {
      damage = 0;
      residue = 0;
      pressure = 0;
      recovery = 0;
      return;
    }
    if (name.equals("damage")) damage = 0;
    else if (name.equals("residue")) residue = 0;
    else if (name.equals("pressure")) pressure = 0;
    else if (name.equals("recovery")) recovery = 0;
  }

  void update(float dt, float analysis) {
    float dtSafe = constrain(dt, 0.001, 0.1);
    float a = constrain(analysis, 0, 1);
    pressure = constrain(pressure + 0.9 * a * dtSafe, 0, 1);
    damage = constrain(damage + pressure * 0.55 * dtSafe, 0, 1);
    residue = constrain(residue + damage * 0.35 * dtSafe, 0, 1);
    recovery = constrain(recovery + 0.35 * dtSafe, 0, 1);
    damage = constrain(damage - recovery * 0.45 * dtSafe, 0, 1);
    residue = constrain(residue - recovery * 0.25 * dtSafe, 0, 1);
    pressure = constrain(pressure - recovery * 0.30 * dtSafe, 0, 1);
  }
}