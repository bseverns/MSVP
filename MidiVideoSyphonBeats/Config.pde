// Shared tunables + defaults for MidiVideoSyphonBeats

// Hard limits for safe MIDI CC mapping
int CFG_LINES_PER_FRAME_MIN   = 10;
int CFG_LINES_PER_FRAME_MAX   = 400;

int CFG_MAX_LINE_SIZE_MIN     = 5;
int CFG_MAX_LINE_SIZE_MAX     = 300;

int CFG_OPACITY_MIN_MIN       = 0;
int CFG_OPACITY_MIN_MAX       = 255;

int CFG_EFFECT_INTERVAL_MIN   = 1;
int CFG_EFFECT_INTERVAL_MAX   = 64;

int CFG_EFFECT_DURATION_MIN   = 1;
int CFG_EFFECT_DURATION_MAX   = 16;

float CFG_BPM_SMOOTHING_MIN   = 0.05;
float CFG_BPM_SMOOTHING_MAX   = 0.6;

// Rig-tuned mode defaults
// Keep generic mode as the default; show launches can opt in without editing data.
boolean CFG_RIG_AUTO_ENABLE_FROM_INTEROP =
  "true".equalsIgnoreCase(System.getenv("MSVP_RIG_TUNED_MODE"));
int     CFG_RIG_DEFAULT_MACRO_CHANNEL = 10;
int     CFG_RIG_DEFAULT_ANALYSIS_CHANNEL = 15;
boolean rigTunedMode = false;

// Proposed Ch 10 note 70 toggle; enable only after live-rig allocation and verification.
boolean CFG_MIDI_BLACKOUT_PRESS_TOGGLE = false;

// OSC defaults
int CFG_OSC_LISTEN_PORT = 9010;
String CFG_OSC_TARGET_HOST = "127.0.0.1";
int CFG_OSC_TARGET_PORT = 9000;

// Video defaults
int CFG_VIDEO_LOAD_TIMEOUT_MS = 5000;

// Runtime parameters
int   effectIntervalBeats;   // every N beats, start effect window
int   effectDurationBeats;   // effect window length in beats
int   linesPerFrame;         // lines drawn per frame in lines effect
int   maxLineSize;           // max line length in pixels
int   opacityMin;            // minimum alpha for lines
int   opacityMax;            // maximum alpha for lines
float bpmSmoothing;          // smoothing for BPM changes

void loadDefaultConfig() {
  effectIntervalBeats = 8;
  effectDurationBeats = 2;

  linesPerFrame       = 100;
  maxLineSize         = 100;

  opacityMin          = 50;
  opacityMax          = 255;

  bpmSmoothing        = 0.3;
}
