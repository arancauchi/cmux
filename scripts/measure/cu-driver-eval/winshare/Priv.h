// Private or undocumented API the prototype probes. Throwaway exploration code.
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue;
@property(retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@property CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)hz;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(retain) NSArray<CGVirtualDisplayMode *> *modes;
@property unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@property(readonly) unsigned int displayID;
@end
unsigned int ws_make_vdisplay(unsigned w, unsigned h, double hz, unsigned hidpi);
void ws_drop_vdisplay(void);
bool ws_focus_record(uint32_t window, uint8_t kind, uint8_t direction);   // SLPSPostEventRecordTo
void ws_set_window_location(CGEventRef e, CGPoint p);                      // CGEventSetWindowLocation
bool ws_sl_post(pid_t pid, CGEventRef e);                                  // SLEventPostToPid
int  ws_ax_window(AXUIElementRef el, CGWindowID *out);                     // _AXUIElementGetWindow
