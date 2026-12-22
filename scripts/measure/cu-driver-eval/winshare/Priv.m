#import "Priv.h"
#import <dlfcn.h>
static CGVirtualDisplay *gDisplay;
unsigned int ws_make_vdisplay(unsigned w, unsigned h, double hz, unsigned hidpi) {
  Class D = NSClassFromString(@"CGVirtualDisplayDescriptor"), M = NSClassFromString(@"CGVirtualDisplayMode"),
        S = NSClassFromString(@"CGVirtualDisplaySettings"), V = NSClassFromString(@"CGVirtualDisplay");
  if (!D || !M || !S || !V) return 0;
  CGVirtualDisplayDescriptor *d = [D new];
  d.queue = dispatch_get_main_queue(); d.name = @"WinShare hidden display";
  d.maxPixelsWide = w * (hidpi ? 2 : 1); d.maxPixelsHigh = h * (hidpi ? 2 : 1);
  d.sizeInMillimeters = CGSizeMake(600, 340); d.productID = 0x1234; d.vendorID = 0x3456; d.serialNum = 1;
  gDisplay = [[V alloc] initWithDescriptor:d];
  CGVirtualDisplaySettings *s = [S new]; s.hiDPI = hidpi;
  s.modes = @[[[M alloc] initWithWidth:w height:h refreshRate:hz]];
  if (![gDisplay applySettings:s]) { gDisplay = nil; return 0; }
  return gDisplay.displayID;
}
void ws_drop_vdisplay(void) { gDisplay = nil; }
static void *sky(const char *n) {
  static void *h; if (!h) h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
  void *p = dlsym(RTLD_DEFAULT, n); return p ? p : (h ? dlsym(h, n) : NULL);
}
// Record layout as documented in cmux-computer-use activation.rs.
bool ws_focus_record(uint32_t window, uint8_t kind, uint8_t direction) {
  int (*post)(const void *, const uint8_t *) = sky("SLPSPostEventRecordTo");
  uint32_t (*conn)(void) = sky("SLSMainConnectionID");
  int (*owner)(uint32_t, uint32_t, uint32_t *) = sky("SLSGetWindowOwner");
  int (*cpsn)(uint32_t, void *) = sky("SLSGetConnectionPSN");
  if (!post || !conn || !owner || !cpsn) return false;
  uint32_t own = 0, psn[2] = {0, 0};
  if (owner(conn(), window, &own) || !own || cpsn(own, psn)) return false;
  uint8_t r[0xF8] = {0}; r[0x04] = 0xF8; r[0x08] = kind; memcpy(r + 0x3C, &window, 4);
  if (kind == 0x0D) r[0x8A] = direction; else { r[0x3A] = 0x10; memset(r + 0x20, 0xFF, 0x10); }
  return post(psn, r) == 0;
}
void ws_set_window_location(CGEventRef e, CGPoint p) {
  static void (*f)(CGEventRef, CGPoint); if (!f) f = sky("CGEventSetWindowLocation"); if (f) f(e, p);
}
bool ws_sl_post(pid_t pid, CGEventRef e) {
  static void (*f)(pid_t, CGEventRef); if (!f) f = sky("SLEventPostToPid"); if (!f) return false; f(pid, e); return true;
}
int ws_ax_window(AXUIElementRef el, CGWindowID *out) {
  static int (*f)(AXUIElementRef, CGWindowID *); if (!f) f = sky("_AXUIElementGetWindow"); return f ? f(el, out) : -1;
}
