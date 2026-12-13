import processing.video.*;
import codeanticode.syphon.*;
import themidibus.*;
import oscP5.*;
import netP5.*;

Movie video;
SyphonServer syphonServer;
MidiBus midiBus;
String videoFilename = "video.mp4";
boolean videoReady = false;
boolean videoFileMissing = false;
boolean videoLoadFailed = false;
String videoStatusMessage = "";
long videoInitMs = -1;
boolean midiReady = false;
boolean midiInitFailed = false;
boolean midiDeviceListsEmpty = false;
String midiStatusMessage = "";
String midiSelectedInputName = "";
boolean midiInputFromInterop = false;
boolean showStatusOverlay = true;
int lastCcChannel = -1;
int lastCcNumber = -1;
int lastCcValue = -1;
int stateOscIntervalMs = 100;
long lastStateOscMs = -1;
long lastStateBeat = -1;

OscP5 oscP5;
NetAddress oscTarget;
int oscListenPort;
String oscTargetHost;
int oscTargetPort;

int currentLineSize;
float currentStrokeWeight;
int currentOpacity;

boolean effectActive = false;
String effectType = "lines";      // "lines" or "rotate"
long effectStartBeat = 0;

float bpm = 100.0;
float videoSpeed = 1.0;

// MIDI clock → BPM
int   ticksPerBeat = 24;
int   tickCounter  = 0;
long  lastBeatTimeMs = -1;
long  beatCount = 0;
long  mediaBeatSerial = 0; // Advances only for received beat ticks, never transport repositioning.
long  lastBeatSeenInDraw = -1;
boolean isPlaying = true;
boolean transportStale = false;
long  lastTickTimeMs = -1;
int   clockDropoutMs = 750;

// Effect type bias (via CC7)
// -1 → always lines, 0 → alternate, +1 → always rotate
int effectBias = 0;

void setup() {
  size(1000, 750, P3D);
  noSmooth();

  loadDefaultConfig();  // from Config.pde
  loadInteropConfig();  // from Interop.pde
  configureRigModeFromInterop();  // from RigMapping.pde
  initPresets(); // from Presets.pde
  loadMediaBank(); // from MediaBank.pde
  initOsc(); // from below
  renderBuffer = createGraphics((int) renderWidth, (int) renderHeight);
  renderBuffer.smooth();
  accumulateBuffer = createGraphics((int) renderWidth, (int) renderHeight);
  feedbackBuffer = createGraphics((int) renderWidth, (int) renderHeight);

  syphonServer = new SyphonServer(this, "MidiVideoSyphonBeats");

  initVideo();

  // Choose correct MIDI input index after checking MidiBus.list() in console
  MidiBus.list();
  // MSVP is a MIDI input endpoint; missing output ports should not block visuals.
  if (!hasNonEmptyMidiInputDeviceList()) {
    midiReady = false;
    midiDeviceListsEmpty = true;
    midiStatusMessage = NO_VALID_MIDI_INPUT_DEVICES_MESSAGE;
    printInteropStatus("none");
  }
  if (!midiDeviceListsEmpty) {
    String[] nameHints = (interopPreferredInputName != null && interopPreferredInputName.length() > 0)
      ? new String[] { interopPreferredInputName }
      : new String[] { "Bus 1", "IAC" };
    int fallbackIndex = (interopPreferredInputName != null && interopPreferredInputName.length() > 0) ? -1 : 1;
    int[] midiInputCandidates = buildMidiInputCandidates(nameHints, fallbackIndex);
    if (midiInputCandidates.length == 0) {
      printNoUsableMidiInputPorts();
      midiReady = false;
      midiInitFailed = true;
      midiStatusMessage = "MIDI ERROR: no usable input found (\"Real Time Sequencer\" is ignored).";
      printInteropStatus("none");
    } else {
      boolean midiInitialized = false;
      String[] inputs = MidiBus.availableInputs();
      for (int i = 0; i < midiInputCandidates.length; i++) {
        int midiInputIndex = midiInputCandidates[i];
        String inputLabel = (inputs != null && midiInputIndex >= 0 && midiInputIndex < inputs.length)
          ? inputs[midiInputIndex]
          : ("index " + midiInputIndex);
        midiBus = safeInputMidiBus(midiInputIndex);
        if (midiBus != null) {
          midiReady = true;
          midiInitialized = true;
          midiSelectedInputName = inputLabel;
          midiInputFromInterop = isInteropSelectedInput(midiSelectedInputName);
          printInteropStatus(midiSelectedInputName);
          break;
        } else {
          println("MIDI init failed for input " + inputLabel + ".");
        }
      }

      if (!midiInitialized) {
        midiBus = null;
        midiReady = false;
        midiInitFailed = true;
        midiStatusMessage = "MIDI ERROR: input init failed. Check console and device list.";
        printInteropStatus("none");
        return;
      }
    }
  }

  updateLineProperties();
}

void initVideo() {
  if (mediaBankReady) return;
  video = null;
  videoReady = false;
  videoFileMissing = false;
  videoLoadFailed = false;
  videoStatusMessage = "";
  videoInitMs = -1;

  java.io.File videoFile = new java.io.File(dataPath(videoFilename));
  if (!videoFile.exists()) {
    videoFileMissing = true;
    videoLoadFailed = true;
    videoStatusMessage = "VIDEO ERROR: missing data/" + videoFilename;
    println(videoStatusMessage);
    return;
  }

  try {
    video = new Movie(this, videoFilename);
    video.loop();
    video.play();
    videoInitMs = millis();
    videoStatusMessage = "Loading data/" + videoFilename + "...";
  } catch (Throwable e) {
    videoLoadFailed = true;
    videoStatusMessage = "VIDEO ERROR: failed to open data/" + videoFilename + ".";
    println(videoStatusMessage);
    e.printStackTrace();
  }
}

void initOsc() {
  oscListenPort = interopOscListenPort > 0 ? interopOscListenPort : CFG_OSC_LISTEN_PORT;
  oscTargetHost = interopOscTargetHost != null && interopOscTargetHost.length() > 0
    ? interopOscTargetHost
    : CFG_OSC_TARGET_HOST;
  oscTargetPort = interopOscTargetPort > 0 ? interopOscTargetPort : CFG_OSC_TARGET_PORT;
  oscP5 = new OscP5(this, oscListenPort);
  oscTarget = new NetAddress(oscTargetHost, oscTargetPort);
  println("OSC listen: " + oscListenPort + " -> target " + oscTargetHost + ":" + oscTargetPort);
}

void draw() {
  updateMediaClock();
  float dt = lastFrameMs <= 0 ? 0.016 : min(0.1, (millis() - lastFrameMs) / 1000.0);
  lastFrameMs = millis();
  visualMemory.update(dt, analysisDepth * frZoneEnergy);

  if (midiReady && beatCount != lastBeatSeenInDraw) {
    onBeat();
    lastBeatSeenInDraw = beatCount;
  }

  if (blackoutActive) {
    renderBuffer.beginDraw();
    renderBuffer.background(0);
    renderBuffer.endDraw();
    syphonServer.sendImage(renderBuffer.get());
    drawHud();
    drawMidiWarningOverlay();
    broadcastStateIfNeeded();
    broadcastMediaState();
    return;
  }

  PImage frame = renderFrame();
  renderBuffer.beginDraw();
  renderBuffer.background(0);

  if (fxActive && fxType != null && !fxType.equals("none")) {
    // renderFrame() already applied the selected effect and memory.
    renderBuffer.image(frame, 0, 0, renderBuffer.width, renderBuffer.height);
  } else if (effectActive && effectType.equals("lines")) {
    renderBuffer.image(frame, 0, 0, renderBuffer.width, renderBuffer.height);
    if (frameCount % 10 == 0) updateLineProperties();
    for (int i = 0; i < linesPerFrame; i++) drawVariableLineTo(renderBuffer, frame);
  } else if (effectActive && effectType.equals("rotate")) {
    PImage copy = frame.get();
    rotateImage(copy);
    renderBuffer.image(copy, 0, 0, renderBuffer.width, renderBuffer.height);
  } else {
    renderBuffer.image(frame, 0, 0, renderBuffer.width, renderBuffer.height);
  }

  renderBuffer.endDraw();
  syphonServer.sendImage(renderBuffer.get());
  image(renderBuffer, 0, 0, width, height);
  drawHud();
  drawMidiWarningOverlay();
  broadcastStateIfNeeded();
  broadcastMediaState();
}

void drawVariableLineTo(PGraphics g, PImage src) {
  int vw = src.width;
  int vh = src.height;
  if (vw == 0 || vh == 0) return;

  int x = int(random(vw));
  int y = int(random(vh));

  color pixelColor = src.get(x, y);
  currentOpacity = int(random(opacityMin, opacityMax + 1));
  pixelColor = color(red(pixelColor), green(pixelColor), blue(pixelColor), currentOpacity);
  g.stroke(pixelColor);

  g.strokeWeight(currentStrokeWeight);
  int lineSize = currentLineSize;

  float r = random(1);

  if (r < 0.25) {
    float angle = random(-PI / 8, PI / 8);
    float x1 = x - lineSize / 2.0 * cos(angle);
    float y1 = y - lineSize / 2.0 * sin(angle);
    float x2 = x + lineSize / 2.0 * cos(angle);
    float y2 = y + lineSize / 2.0 * sin(angle);
    g.line(x1, y1, x2, y2);

  } else if (r < 0.5) {
    float angle = random(-PI / 8, PI / 8);
    float x1 = x - lineSize / 2.0 * sin(angle);
    float y1 = y - lineSize / 2.0 * cos(angle);
    float x2 = x + lineSize / 2.0 * sin(angle);
    float y2 = y + lineSize / 2.0 * cos(angle);
    g.line(x1, y1, x2, y2);

  } else if (r < 0.75) {
    g.line(x - lineSize / 2.0, y - lineSize / 2.0,
           x + lineSize / 2.0, y + lineSize / 2.0);

  } else {
    g.line(x - lineSize / 2.0, y + lineSize / 2.0,
           x + lineSize / 2.0, y - lineSize / 2.0);
  }
}

String lastMediaSignature = "";
long lastFrameMs = 0;

void broadcastMediaState() {
  ClipDef c = activeClip;
  String signature = (c == null ? "none" : c.id)
    + "|" + (c != null && c.frozen)
    + "|" + fxType + "|" + nf(fxStrength, 0, 2)
    + "|" + nf(visualMemory.damage, 0, 2) + "|" + nf(visualMemory.residue, 0, 2)
    + "|" + nf(visualMemory.pressure, 0, 2) + "|" + nf(visualMemory.recovery, 0, 2)
    + "|" + mediaStatus
    + "|" + (int) renderWidth + "x" + (int) renderHeight;
  if (signature.equals(lastMediaSignature)) return;
  lastMediaSignature = signature;

  if (oscP5 == null || oscTarget == null) return;
  sendOsc("/msvp/state/clip", c == null ? "none" : c.id);
  sendOsc("/msvp/state/media/status", mediaStatus);
  sendOsc("/msvp/state/frozen", c != null && c.frozen ? 1 : 0);
  sendOsc("/msvp/state/effect", fxType);
  sendOsc("/msvp/state/memory/damage", visualMemory.damage);
  sendOsc("/msvp/state/memory/residue", visualMemory.residue);
  sendOsc("/msvp/state/memory/pressure", visualMemory.pressure);
  sendOsc("/msvp/state/memory/recovery", visualMemory.recovery);
  sendOsc("/msvp/state/render/width", (int) renderWidth);
  sendOsc("/msvp/state/render/height", (int) renderHeight);
}

void updateVideoStatus() {
  if (videoReady) return;
  if (videoFileMissing || videoLoadFailed) return;
  if (video != null && video.width > 0 && video.height > 0) {
    videoReady = true;
    videoStatusMessage = "";
    return;
  }
  if (videoInitMs >= 0 && millis() - videoInitMs > CFG_VIDEO_LOAD_TIMEOUT_MS) {
    videoLoadFailed = true;
    videoStatusMessage = "VIDEO ERROR: timed out loading " + videoFilename + ". Use an H.264 MP4.";
    println(videoStatusMessage);
  }
}

boolean isVideoReady() {
  return video != null && videoReady && video.width > 0 && video.height > 0;
}

void onBeat() {
  // Start new effect window based on config + bias
  if (!effectActive && beatCount > 0 && beatCount % effectIntervalBeats == 0) {
    effectActive = true;
    effectStartBeat = beatCount;

    if (effectBias < 0) {
      effectType = "lines";
    } else if (effectBias > 0) {
      effectType = "rotate";
    } else {
      effectType = effectType.equals("lines") ? "rotate" : "lines";
    }
  }

  // End current effect window
  if (effectActive && beatCount - effectStartBeat >= effectDurationBeats) {
    effectActive = false;
  }

  broadcastStateNow();
}

void drawVariableLine() {
  int vw = video.width;
  int vh = video.height;
  if (vw == 0 || vh == 0) return;

  int x = int(random(vw));
  int y = int(random(vh));

  color pixelColor = video.get(x, y);
  currentOpacity = int(random(opacityMin, opacityMax + 1));
  pixelColor = color(red(pixelColor), green(pixelColor), blue(pixelColor), currentOpacity);
  stroke(pixelColor);

  strokeWeight(currentStrokeWeight);
  int lineSize = currentLineSize;

  float r = random(1);

  if (r < 0.25) {
    float angle = random(-PI / 8, PI / 8);
    float x1 = x - lineSize / 2.0 * cos(angle);
    float y1 = y - lineSize / 2.0 * sin(angle);
    float x2 = x + lineSize / 2.0 * cos(angle);
    float y2 = y + lineSize / 2.0 * sin(angle);
    line(x1, y1, x2, y2);

  } else if (r < 0.5) {
    float angle = random(-PI / 8, PI / 8);
    float x1 = x - lineSize / 2.0 * sin(angle);
    float y1 = y - lineSize / 2.0 * cos(angle);
    float x2 = x + lineSize / 2.0 * sin(angle);
    float y2 = y + lineSize / 2.0 * cos(angle);
    line(x1, y1, x2, y2);

  } else if (r < 0.75) {
    line(x - lineSize / 2.0, y - lineSize / 2.0,
         x + lineSize / 2.0, y + lineSize / 2.0);

  } else {
    line(x - lineSize / 2.0, y + lineSize / 2.0,
         x + lineSize / 2.0, y - lineSize / 2.0);
  }
}

void rotateImage(PImage img) {
  int layers = min(img.width, img.height) / 2;

  for (int layer = 0; layer < layers; layer++) {
    color prevColor = img.get(layer, layer);

    for (int column = layer + 1; column < img.width - layer; column++) {
      color nextColor = img.get(column, layer);
      img.set(column, layer, prevColor);
      prevColor = nextColor;
    }

    for (int row = layer + 1; row < img.height - layer; row++) {
      color nextColor = img.get(img.width - layer - 1, row);
      img.set(img.width - layer - 1, row, prevColor);
      prevColor = nextColor;
    }

    for (int column = img.width - layer - 2; column >= layer; column--) {
      color nextColor = img.get(column, img.height - layer - 1);
      img.set(column, img.height - layer - 1, prevColor);
      prevColor = nextColor;
    }

    for (int row = img.height - layer - 2; row >= layer; row--) {
      color nextColor = img.get(layer, row);
      img.set(layer, row, prevColor);
      prevColor = nextColor;
    }
  }
}

void updateLineProperties() {
  currentLineSize = int(random(10, maxLineSize));
  currentStrokeWeight = random(1, 5);
}

void drawHud() {
  if (!showStatusOverlay) {
    return;
  }
  // HUD
  fill(255);
  textSize(14);
  text("BPM: " + nf(bpm, 0, 1), 10, 20);
  text("Beat: " + beatCount, 10, 40);
  text("Effect: " + effectType + (effectActive ? " (ON)" : " (OFF)"), 10, 60);
  text("Lines/frame: " + linesPerFrame, 10, 80);
  text("IntervalBeats: " + effectIntervalBeats + "  DurationBeats: " + effectDurationBeats, 10, 100);
  text("Preset: " + activePresetName, 10, 120);
  text("Transport: " + formatTransportStatus(), 10, 140);
  text("MIDI in: " + formatMidiInputStatus(), 10, 160);
  text("Last CC: " + formatLastCc(), 10, 180);
  text("Video: " + formatVideoStatus(), 10, 200);
  ClipDef hc = activeClip;
  text("Clip: " + (hc == null ? "none" : hc.id)
    + (hc != null && hc.frozen ? " [FROZEN]" : "")
    + "  FX: " + fxType
    + "  Render: " + (int) renderWidth + "x" + (int) renderHeight, 10, 220);
  if (!midiReady) {
    text("MIDI: not connected (see console)", 10, 220);
    if (midiStatusMessage != null && !midiStatusMessage.equals("")) {
      text(midiStatusMessage, 10, 240);
    }
  }
}

void drawNoValidMidiBanner() {
  // Loud banner so you don't miss that there are zero usable MIDI ports.
  pushStyle();
  fill(160, 0, 0, 220);
  noStroke();
  rect(0, 0, width, 36);
  fill(255);
  textAlign(LEFT, TOP);
  textSize(18);
  String bannerMessage = midiDeviceListsEmpty
    ? midiStatusMessage
    : "No valid MIDI ports detected";
  text(bannerMessage, 14, 8);
  popStyle();
}

void drawMidiMissingOverlay() {
  // Loud overlay so you can spot the missing MIDI at a glance.
  pushStyle();
  fill(0, 180);
  noStroke();
  rect(0, 0, width, height);
  fill(255);
  textAlign(CENTER, CENTER);
  textSize(36);
  text("No MIDI port; check console", width / 2.0, height / 2.0);
  popStyle();
}

void drawMidiInitFailedOverlay() {
  // MIDI init exploded; keep the message loud and unmissable.
  pushStyle();
  fill(120, 0, 0, 200);
  noStroke();
  rect(0, 0, width, height);
  fill(255);
  textAlign(CENTER, CENTER);
  textSize(36);
  text("MIDI init failed; see console", width / 2.0, height / 2.0);
  popStyle();
}

void drawMidiWarningOverlay() {
  if (midiDeviceListsEmpty) {
    drawNoValidMidiBanner();
  }
  if (midiInitFailed) {
    drawMidiInitFailedOverlay();
  }
}

void drawVideoStatusOverlay() {
  pushStyle();
  fill(0, 180);
  noStroke();
  rect(0, 0, width, height);
  fill(255);
  textAlign(CENTER, CENTER);
  textSize(28);

  String headline = "Loading video...";
  if (videoFileMissing) {
    headline = "Missing data/" + videoFilename;
  } else if (videoLoadFailed) {
    headline = "Video load failed";
  }

  text(headline, width / 2.0, height / 2.0 - 18);

  textSize(16);
  String detail = videoStatusMessage;
  if (detail == null || detail.equals("")) {
    detail = "Place a playable H.264 MP4 at data/" + videoFilename;
  }
  text(detail, width / 2.0, height / 2.0 + 18);
  popStyle();
}

// Video frames
void movieEvent(Movie m) {
  m.read();
  if (m != null && m.width > 0 && m.height > 0) {
    videoReady = true;
    videoLoadFailed = false;
    videoStatusMessage = "";
  }
}

// MIDI clock → BPM + beatCount
void rawMidi(byte[] data) {
  if (!midiReady) return;
  if (data == null || data.length == 0) return;

  int status = data[0] & 0xFF;

  if (status == 0xFA) {  // Start
    tickCounter = 0;
    beatCount = 0;
    lastBeatTimeMs = -1;
    lastTickTimeMs = millis();
    transportStale = false;
    isPlaying = true;
    return;
  } else if (status == 0xFC) {  // Stop
    isPlaying = false;
    lastBeatTimeMs = -1;
    return;
  } else if (status == 0xFB) {  // Continue
    isPlaying = true;
    transportStale = false;
    lastTickTimeMs = millis();
    return;
  } else if (status == 0xF2 && data.length >= 3) {  // Song Position Pointer
    int lsb = data[1] & 0x7F;
    int msb = data[2] & 0x7F;
    int songPosition = (msb << 7) | lsb; // in 16th notes
    beatCount = songPosition / 4;
    tickCounter = (songPosition % 4) * (ticksPerBeat / 4);
    lastBeatTimeMs = -1;
    return;
  }

  if (status == 0xF8) {  // MIDI Clock tick
    long now = millis();
    if (lastTickTimeMs >= 0 && (now - lastTickTimeMs > clockDropoutMs || now < lastTickTimeMs)) lastBeatTimeMs = -1;
    lastTickTimeMs = now;
    transportStale = false;
    if (!isPlaying) return;
    tickCounter++;

    if (tickCounter >= ticksPerBeat) {
      beatCount++;
      mediaBeatSerial++;

      if (lastBeatTimeMs >= 0) {
        float deltaMs = now - lastBeatTimeMs;
        if (deltaMs > 0) {
          float instantBpm = 60000.0 / deltaMs;
          bpm = lerp(bpm, instantBpm, bpmSmoothing);
        }
      }
      lastBeatTimeMs = now;
      tickCounter = 0;
    }
  }
}

// Generic MIDI CC mappings (any channel)
void controllerChange(int channel, int number, int value) {
  if (!midiReady) return;
  lastCcChannel = channel;
  lastCcNumber = number;
  lastCcValue = value;

  // H.E.A.T. clip lane (Ch 10, 0-based 9) and memory lane.
  if (channel == 9) {
    if (number == 80) { setMemory("damage", value / 127.0); return; }
    if (number == 81) { setMemory("residue", value / 127.0); return; }
    if (number == 82) { setMemory("pressure", value / 127.0); return; }
    if (number == 83) { setMemory("recovery", value / 127.0); return; }
    if (number == 84) { setClipFrozen(value > 0); return; }
    if (number == 85) { if (value > 0) retriggerClip(); return; }
    if (number == 86) { setClipSpeed(value / 127.0); return; }
    if (number == 87) { setClipDirection(value < 64 ? -1 : 1); return; }
    if (number == 88) { setClipLoop(value > 0); return; }
    if (number == 64) { manualOverrideActive = value > 0; return; }
    if (number == 120 || number == 121) { resetMemory("all"); return; }
  }

  // Manual analysis depth (Ch 15, 0-based 14), separate from frZone CC 20/22/23/24.
  if (channel == 14 && number == 90) {
    analysisDepth = constrain(value / 127.0, 0, 1);
    return;
  }

  handleControllerChange(channel, number, value);
}

// Optional note mapping hooks
void noteOn(int channel, int pitch, int velocity) {
  if (!midiReady) return;
  if (channel == 9 && pitch == 63) {
    setBlackout(velocity > 0);
    return;
  }
  if (CFG_MIDI_BLACKOUT_PRESS_TOGGLE && channel == 9 && pitch == 70) {
    if (velocity > 0) setBlackout(!blackoutActive);
    return;
  }
  if (channel == 9 && pitch >= 72 && pitch <= 79 && velocity > 0) {
    selectClip("clip_" + nf(pitch - 71, 2, 0), true);
    return;
  }
  handleSceneNoteOn(channel, pitch, velocity);
  // Example: pad to reset config
  // if (pitch == 36 && velocity > 0) loadDefaultConfig();
}

void noteOff(int channel, int pitch, int velocity) {
  if (!midiReady) return;
  if (channel == 9 && pitch == 63) { setBlackout(false); return; }
  if (CFG_MIDI_BLACKOUT_PRESS_TOGGLE && channel == 9 && pitch == 70) return;
  handleSceneNoteOff(channel, pitch);
}

void keyPressed() {
  if (key == '?') {
    showStatusOverlay = !showStatusOverlay;
  }
}

void oscEvent(OscMessage message) {
  if (message == null) return;
  String address = message.addrPattern();
  String args = "";
  int count = message.typetag().length();
  for (int i = 0; i < count; i++) {
    if (args.length() > 0) args += ", ";
    args += message.get(i).toString();
  }
  println("OSC recv " + address + " " + args);

  if (address.startsWith("/msvp/macro/")) {
    if (rigTunedMode && message.typetag().length() >= 1) {
      String param = address.substring("/msvp/macro/".length());
      float value = message.get(0).floatValue();
      setParamNormalized(param, value);
    }
    return;
  } else if (address.startsWith("/msvp/analysis/")) {
    if (rigTunedMode && message.typetag().length() >= 1) {
      String param = address.substring("/msvp/analysis/".length());
      float value = message.get(0).floatValue();
      biasParamNormalized(param, value);
    }
    return;
  } else if (address.equals("/msvp/clip/select")) {
    if (message.typetag().length() >= 1) selectClip(message.get(0).stringValue(), false);
    return;
  } else if (address.equals("/msvp/clip/retrigger")) {
    if (oscMessageIsActive(message)) retriggerClip();
    return;
  } else if (address.equals("/msvp/clip/freeze")) {
    setClipFrozen(oscMessageIsActive(message));
    return;
  } else if (address.equals("/msvp/clip/speed")) {
    if (message.typetag().length() >= 1) setClipSpeed(message.get(0).floatValue());
    return;
  } else if (address.equals("/msvp/clip/direction")) {
    if (message.typetag().length() >= 1) setClipDirection(message.get(0).floatValue() < 0 ? -1 : 1);
    return;
  } else if (address.equals("/msvp/clip/loop")) {
    setClipLoop(oscMessageIsActive(message));
    return;
  } else if (address.startsWith("/msvp/clip/")) {
    String id = address.substring("/msvp/clip/".length());
    if (id.length() > 0) selectClip(id, false);
    return;
  } else if (address.equals("/msvp/effect")) {
    if (message.typetag().length() >= 2) {
      String type = message.get(0).stringValue();
      float strength = constrain(message.get(1).floatValue(), 0, 1);
      if (type.equals("hold")) {
        fxHold = strength > 0.5;
        fxHoldFrame = fxHold ? renderFrame() : null;
      } else {
        fxType = type;
        fxStrength = strength;
        fxActive = !type.equals("none");
      }
    }
    return;
  } else if (address.equals("/msvp/effect/clear")) {
    fxActive = false;
    fxType = "none";
    fxHold = false;
    fxHoldFrame = null;
    return;
  } else if (address.equals("/msvp/memory/set")) {
    if (message.typetag().length() >= 2) {
      setMemory(message.get(0).stringValue(), message.get(1).floatValue());
    }
    return;
  } else if (address.equals("/msvp/memory/reset")) {
    if (message.typetag().length() >= 1) resetMemory(message.get(0).stringValue());
    else resetMemory("all");
    return;
  } else if (address.equals("/msvp/analysis/depth")) {
    if (message.typetag().length() >= 1) analysisDepth = constrain(message.get(0).floatValue(), 0, 1);
    return;
  } else if (address.equals("/video/scene/intro")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetIntro);
    } else {
      releaseSceneOverride("intro");
    }
    return;
  } else if (address.equals("/video/scene/crash")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetCrash);
    } else {
      releaseSceneOverride("crash");
    }
    return;
  } else if (address.equals("/video/scene/soft")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetSoft);
    } else {
      releaseSceneOverride("soft");
    }
    return;
  } else if (address.equals("/video/scene/payday")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetHeatPayday);
    } else {
      releaseSceneOverride("heat_payday");
    }
    return;
  } else if (address.equals("/video/scene/whips_chains_whistles_yoyos")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetHeatWhips);
    } else {
      releaseSceneOverride("heat_whips");
    }
    return;
  } else if (address.equals("/video/scene/yahoo_boys")) {
    if (oscMessageIsActive(message)) {
      applySceneOverride(presetHeatYahoo);
    } else {
      releaseSceneOverride("heat_yahoo");
    }
    return;
  } else if (address.equals("/video/scene/neutral")) {
    if (oscMessageIsActive(message)) {
      applyPresetByName("neutral");
    }
    return;
  } else if (address.equals("/video/scene/clean_camera")) {
    if (oscMessageIsActive(message)) {
      applyPresetByName("neutral");
    }
    return;
  } else if (address.equals("/msvp/preset/neutral")) {
    if (oscMessageIsActive(message)) {
      applyPresetByName("neutral");
    }
    return;
  } else if (address.equals("/nw_wrld/feed/blackout")) {
    setBlackout(oscMessageBoolean(message));
    return;
  } else if (address.equals("/msvp/blackout")) {
    setBlackout(oscMessageBoolean(message));
    return;
  } else if (address.equals("/rig/state/manual_override")) {
    manualOverrideActive = oscMessageIsActive(message);
    return;
  } else if (address.equals("/rig/state/blackout")) {
    setBlackout(oscMessageBoolean(message));
    return;
  }

  if (address.equals("/preset")) {
    if (message.typetag().length() >= 1) {
      applyPresetByName(message.get(0).stringValue());
    }
  } else if (address.equals("/param")) {
    if (message.typetag().length() >= 2) {
      String name = message.get(0).stringValue();
      float value = message.get(1).floatValue();
      setParam(name, value);
    }
  } else if (address.equals("/bias")) {
    if (message.typetag().length() >= 2) {
      String name = message.get(0).stringValue();
      float value = message.get(1).floatValue();
      biasParam(name, value);
    }
  } else if (address.equals("/blackout")) {
    if (message.typetag().length() >= 1) {
      float value = message.get(0).floatValue();
      setBlackout(value > 0.5);
    }
  }
}

boolean oscMessageIsActive(OscMessage message) {
  if (message == null) return false;
  String types = message.typetag();
  if (types == null || types.length() == 0) return true;
  try {
    float value = message.get(0).floatValue();
    return value > 0.0;
  } catch (Throwable e) {
    try {
      String value = message.get(0).stringValue();
      if (value == null) return false;
      String trimmed = value.trim().toLowerCase();
      return trimmed.equals("1") || trimmed.equals("true") || trimmed.equals("on");
    } catch (Throwable inner) {
      return false;
    }
  }
}

boolean oscMessageBoolean(OscMessage message) {
  if (message == null) return false;
  String types = message.typetag();
  if (types == null || types.length() == 0) return true;
  try {
    float value = message.get(0).floatValue();
    return value > 0.0;
  } catch (Throwable e) {
    try {
      String value = message.get(0).stringValue();
      if (value == null) return false;
      String trimmed = value.trim().toLowerCase();
      return trimmed.equals("1") || trimmed.equals("true") || trimmed.equals("on");
    } catch (Throwable inner) {
      return false;
    }
  }
}

void sendOsc(String address, Object... args) {
  if (oscP5 == null || oscTarget == null) return;
  OscMessage message = new OscMessage(address);
  if (args != null) {
    for (int i = 0; i < args.length; i++) {
      Object arg = args[i];
      if (arg instanceof Integer) {
        message.add(((Integer) arg).intValue());
      } else if (arg instanceof Float) {
        message.add(((Float) arg).floatValue());
      } else if (arg instanceof Double) {
        message.add(((Double) arg).floatValue());
      } else if (arg instanceof Boolean) {
        message.add(((Boolean) arg).booleanValue() ? 1 : 0);
      } else {
        message.add(String.valueOf(arg));
      }
    }
  }
  println("OSC send " + oscTargetHost + ":" + oscTargetPort + " " + address);
  oscP5.send(message, oscTarget);
}

void broadcastStateIfNeeded() {
  if (oscP5 == null || oscTarget == null) return;
  if (beatCount != lastStateBeat) {
    broadcastStateNow();
    return;
  }
  long now = millis();
  if (lastStateOscMs >= 0 && now - lastStateOscMs < stateOscIntervalMs) {
    return;
  }

  lastStateOscMs = now;
  sendOsc("/msvp/state/bpm", bpm);
  sendOsc("/msvp/state/beat", (int) beatCount);
  sendOsc("/msvp/state/preset", activePresetName);
  sendOsc("/msvp/state/effectActive", effectActive ? 1 : 0);
  sendOsc("/msvp/state/blackout", blackoutActive ? 1 : 0);
}

void broadcastStateNow() {
  if (oscP5 == null || oscTarget == null) return;
  lastStateBeat = beatCount;
  lastStateOscMs = millis();
  sendOsc("/msvp/state/bpm", bpm);
  sendOsc("/msvp/state/beat", (int) beatCount);
  sendOsc("/msvp/state/preset", activePresetName);
  sendOsc("/msvp/state/effectActive", effectActive ? 1 : 0);
  sendOsc("/msvp/state/blackout", blackoutActive ? 1 : 0);
}

String formatTransportStatus() {
  if (!isPlaying) return "stopped";
  if (transportStale) return "stale";
  return "playing";
}

String formatMidiInputStatus() {
  String label = (midiSelectedInputName == null || midiSelectedInputName.length() == 0)
    ? "none"
    : midiSelectedInputName;
  if (midiInputFromInterop) {
    return label + " (interop)";
  }
  return label;
}

String formatLastCc() {
  if (lastCcNumber < 0) return "none";
  int displayChannel = lastCcChannel + 1;
  return "ch " + displayChannel + " cc " + lastCcNumber + " val " + lastCcValue;
}

String formatVideoStatus() {
  if (isVideoReady()) return "ready";
  if (videoFileMissing) return "missing";
  if (videoLoadFailed) return "failed";
  return "loading";
}

boolean isInteropSelectedInput(String inputName) {
  if (!interopLoaded) return false;
  if (interopPreferredInputName == null || interopPreferredInputName.length() == 0) return false;
  if (inputName == null || inputName.length() == 0) return false;
  String preferred = interopPreferredInputName.toLowerCase();
  String actual = inputName.toLowerCase();
  return actual.indexOf(preferred) >= 0;
}
