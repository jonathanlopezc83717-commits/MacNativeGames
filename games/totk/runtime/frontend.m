/* Native macOS window and VI service adapter. No guest frame is synthesized. */
#import <Cocoa/Cocoa.h>
#import <QuartzCore/CAMetalLayer.h>
#import <Metal/Metal.h>
#import <CoreVideo/CoreVideo.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <stdatomic.h>
#include <math.h>
#include "runtime.h"
#include "game_version.h"
#include "totk_ui_lang.h"
#include "gamepad_layout.h"
#include "../third_party/d2r_gfx/gfx/nvn/totk_mfx_mode.h"
int mfxup_output_enabled(void);
static NSWindow *window;
uint64_t dm_nvn_frame_count(void);   /* gfx/nvn/hle_nvn.c: game frames presented so far */
static CAMetalLayer *metalLayer;
static NSView *bootOverlay;
static NSTextField *bootStage,*bootDetail;
static NSProgressIndicator *bootProgress;
static NSView *shortcutHelp;
/* Mouse mode (key 7, runtime/gamepad.m): while it is on and the window has the keyboard, the window holds the pointer --
   moved to the window's centre, detached from the mouse and hidden -- and sends the mouse's buttons and movement to
   gamepad.m. It lets go when the window loses the keyboard (Command-Tab, a click elsewhere), during text entry and when
   mouse mode goes off (front_mouse_update). */
static BOOL mouseHeld;
static int textEntryOpen;
static void front_mouse_update(void);
int taa_enabled(void);   /* third_party/d2r_gfx/gfx/nvn/totk_taa.m: key 5 */
int taa_effective(void);   /* a frame has been anti-aliased */
static uint64_t bootStartNS;
static _Atomic uint64_t presentedFrames;
static _Atomic int warmPending;
static CVDisplayLinkRef displayLink;
static _Atomic int focused;
static pthread_mutex_t vsyncLock=PTHREAD_MUTEX_INITIALIZER;
static void *vsyncEvents[16];
static unsigned vsyncCount;
void hle_bind_system_event(void *,int);
void hle_signal_system_event(void *);
void runtime_amiibo_set_path(const char *);   /* applet_host.c: writes amiibo.txt */
int setting_read(const char *name, char *word, size_t size, char *path, size_t path_size);   /* gamepad.m */
void setting_write(const char *name, const char *word, const char *what);
void runtime_input_suspend(int);
void *front_metal_layer(void){return (__bridge void *)metalLayer;}
void front_frame_presented(void){
 if(atomic_fetch_add_explicit(&presentedFrames,1,memory_order_relaxed)==0){
  fprintf(stderr,"[totk-boot] %.3f first presented frame\n",(runtime_now_ns()-bootStartNS)/1e9);
  dispatch_async(dispatch_get_main_queue(), ^{if(!atomic_load(&warmPending))bootOverlay.hidden=YES;});
 }
}
void runtime_boot_progress(const char *stage,uint64_t done,uint64_t total){
 static const char *last;
 if(stage!=last){fprintf(stderr,"[totk-boot] %.3f %s\n",bootStartNS?(runtime_now_ns()-bootStartNS)/1e9:0,stage?stage:"startup");last=stage;}
 NSString *s=[NSString stringWithUTF8String:stage?stage:TOTK_UI("正在启动","Starting")];
 dispatch_async(dispatch_get_main_queue(), ^{
  if(!bootOverlay||bootOverlay.hidden)return;
  bootStage.stringValue=s;
  if(total){bootDetail.stringValue=[NSString stringWithFormat:@"%.1f / %.1f GB",done/1e9,total/1e9];
   bootProgress.indeterminate=NO;bootProgress.doubleValue=(double)done/(double)total*100.0;}
  else {bootDetail.stringValue=@(TOTK_UI("正在处理，请稍候","Working, please wait"));bootProgress.indeterminate=YES;[bootProgress startAnimation:nil];}
 });
}
void runtime_boot_count(const char *stage,uint64_t done,uint64_t total){
 /* Steps counted in items, not bytes (the shader import: tens of thousands of files, minutes on a phone). */
 static const char *last;
 if(stage!=last){fprintf(stderr,"[totk-boot] %.3f %s\n",bootStartNS?(runtime_now_ns()-bootStartNS)/1e9:0,stage?stage:"startup");last=stage;}
 NSString *s=[NSString stringWithUTF8String:stage?stage:TOTK_UI("正在启动","Starting")];
 dispatch_async(dispatch_get_main_queue(), ^{
  if(!bootOverlay||bootOverlay.hidden)return;
  bootStage.stringValue=s;bootDetail.stringValue=[NSString stringWithFormat:@"%llu / %llu",(unsigned long long)done,(unsigned long long)total];
  if(total){bootProgress.indeterminate=NO;bootProgress.doubleValue=(double)done/(double)total*100.0;}
 });
}
void runtime_boot_status(const char *stage,const char *detail){
 if(bootStartNS)fprintf(stderr,"[totk-boot] %.3f %s — %s\n",(runtime_now_ns()-bootStartNS)/1e9,stage?stage:"startup",detail?detail:"");
 NSString *s=[NSString stringWithUTF8String:stage?stage:TOTK_UI("正在启动","Starting")];
 NSString *d=[NSString stringWithUTF8String:detail?detail:TOTK_UI("正在处理，请稍候","Working, please wait")];
 dispatch_async(dispatch_get_main_queue(), ^{
  if(!bootOverlay||bootOverlay.hidden)return;
  bootStage.stringValue=s;bootDetail.stringValue=d;
  bootProgress.indeterminate=YES;[bootProgress startAnimation:nil];
 });
}
void runtime_warm_progress(uint64_t done,uint64_t total,uint64_t shaders,uint64_t shader_total,uint64_t pipelines,uint64_t pipeline_total){
 atomic_store(&warmPending,1);
 dispatch_async(dispatch_get_main_queue(), ^{
  if(!bootOverlay||bootOverlay.hidden)return;
  double percent=total ? fmin(100.0,(double)done/(double)total*100.0) : 100.0;
  bootStage.stringValue=[NSString stringWithFormat:@(TOTK_UI("预热着色器与管线 %.0f%%","Warming shaders and pipelines %.0f%%")),floor(percent)];
  bootDetail.stringValue=[NSString stringWithFormat:@(TOTK_UI("已处理 %llu/%llu 项 · 着色器 %llu/%llu · 管线 %llu/%llu","%llu/%llu items · shaders %llu/%llu · pipelines %llu/%llu")),
      (unsigned long long)done,(unsigned long long)total,(unsigned long long)shaders,(unsigned long long)shader_total,
      (unsigned long long)pipelines,(unsigned long long)pipeline_total];
  bootProgress.indeterminate=NO;
  bootProgress.doubleValue=percent;
 });
}
void runtime_warm_done(void){
 atomic_store(&warmPending,0);
 dispatch_async(dispatch_get_main_queue(), ^{if(atomic_load(&presentedFrames))bootOverlay.hidden=YES;});
}
uint64_t front_game_res(int docked){(void)docked;return (720ULL<<32)|1280;}
/* TOTK_ASSUME_FOCUS=1: unattended test runs. macOS refuses to activate an app launched from the background while the user is working in
   another one; the window then never becomes key, GetCurrentFocusState stays 0 and the game waits before its first frame. In this mode the
   game is told it is focused, and the window is shown without taking the keyboard from the user (scripted input does not need it). */
static int assume_focus(void){static int v=-1;if(v<0){const char *e=getenv("TOTK_ASSUME_FOCUS");v=e&&atoi(e);}return v;}
/* Keep the guest active when the macOS window loses key status. Native input is still cleared
   in windowDidResignKey so a held key cannot remain stuck while another app has focus. */
int runtime_front_focus(void){return 1;}
static CVReturn vsync_callback(CVDisplayLinkRef link,const CVTimeStamp *now,const CVTimeStamp *output,CVOptionFlags flags,CVOptionFlags *out,void *ctx){
 (void)link;(void)now;(void)output;(void)flags;(void)out;(void)ctx;
 pthread_mutex_lock(&vsyncLock);for(unsigned i=0;i<vsyncCount;i++)hle_signal_system_event(vsyncEvents[i]);pthread_mutex_unlock(&vsyncLock);return kCVReturnSuccess;
}
@interface TOTKInputView:NSView
@property(strong) NSTimer *cursorHideTimer;
@property BOOL cursorAutoHideActive;
@property BOOL cursorIsHidden;
-(void)setCursorAutoHideEnabled:(BOOL)enabled;
@end
@implementation TOTKInputView
-(BOOL)acceptsFirstResponder{return YES;}
-(void)keyDown:(NSEvent *)e{runtime_input_key(e.keyCode,1);}
-(void)keyUp:(NSEvent *)e{runtime_input_key(e.keyCode,0);}
-(void)flagsChanged:(NSEvent *)e{if(e.keyCode==56)runtime_input_key(56,!!(e.modifierFlags&NSEventModifierFlagShift));if(e.keyCode==58)runtime_input_key(58,!!(e.modifierFlags&NSEventModifierFlagOption));}
/* The game has no mouse controls. In native full screen, keep the pointer out of the picture while idle, but show it again
   as soon as it moves; restore it when the window loses focus or leaves full screen. */
-(void)hideCursorIfIdle:(NSTimer *)timer{
 (void)timer;self.cursorHideTimer=nil;
 if(!self.cursorAutoHideActive||!self.window.isKeyWindow||!(self.window.styleMask&NSWindowStyleMaskFullScreen))return;
 if(!self.cursorIsHidden){[NSCursor hide];self.cursorIsHidden=YES;}
}
-(void)mouseMoved:(NSEvent *)e{
 if(mouseHeld){runtime_mouse_move(e.deltaX,e.deltaY);return;}
 if(!self.cursorAutoHideActive)return;
 [self.cursorHideTimer invalidate];self.cursorHideTimer=nil;
 if(self.cursorIsHidden){[NSCursor unhide];self.cursorIsHidden=NO;}
 self.cursorHideTimer=[NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(hideCursorIfIdle:) userInfo:nil repeats:NO];
}
-(void)mouseDragged:(NSEvent *)e{if(mouseHeld)runtime_mouse_move(e.deltaX,e.deltaY);}
-(void)rightMouseDragged:(NSEvent *)e{if(mouseHeld)runtime_mouse_move(e.deltaX,e.deltaY);}
-(void)otherMouseDragged:(NSEvent *)e{if(mouseHeld)runtime_mouse_move(e.deltaX,e.deltaY);}
-(void)mouseDown:(NSEvent *)e{(void)e;if(mouseHeld)runtime_mouse_button(0,1);}
-(void)mouseUp:(NSEvent *)e{(void)e;runtime_mouse_button(0,0);}
-(void)rightMouseDown:(NSEvent *)e{(void)e;if(mouseHeld)runtime_mouse_button(1,1);}   /* no context menu */
-(void)rightMouseUp:(NSEvent *)e{(void)e;runtime_mouse_button(1,0);}
-(void)otherMouseDown:(NSEvent *)e{if(mouseHeld)runtime_mouse_button((int)e.buttonNumber,1);}   /* 2 middle, 3 and 4 the side buttons */
-(void)otherMouseUp:(NSEvent *)e{runtime_mouse_button((int)e.buttonNumber,0);}
-(void)setCursorAutoHideEnabled:(BOOL)enabled{
 self.cursorAutoHideActive=enabled;
 [self.cursorHideTimer invalidate];self.cursorHideTimer=nil;
 if(enabled){
  self.window.acceptsMouseMovedEvents=YES;
  self.cursorHideTimer=[NSTimer scheduledTimerWithTimeInterval:1.5 target:self selector:@selector(hideCursorIfIdle:) userInfo:nil repeats:NO];
 }else{
  if(self.cursorIsHidden){[NSCursor unhide];self.cursorIsHidden=NO;}
  self.window.acceptsMouseMovedEvents=mouseHeld;
 }
}
@end
static void front_mouse_update(void){   /* main thread; also runtime/gamepad.m's hook when mouse mode changes */
 BOOL want=window&&runtime_mouse_enabled()&&window.isKeyWindow&&!textEntryOpen;
 if(want==mouseHeld)return;
 mouseHeld=want;
 if(want){
  NSRect f=[window convertRectToScreen:window.contentView.frame];CGFloat top=NSMaxY(NSScreen.screens.firstObject.frame);
  CGWarpMouseCursorPosition(CGPointMake(NSMidX(f),top-NSMidY(f)));   /* clicks land in the window */
  CGAssociateMouseAndMouseCursorPosition(false);[NSCursor hide];window.acceptsMouseMovedEvents=YES;
 }else{
  CGAssociateMouseAndMouseCursorPosition(true);[NSCursor unhide];runtime_mouse_release();
  window.acceptsMouseMovedEvents=((TOTKInputView *)window.contentView).cursorAutoHideActive;
 }
 fprintf(stderr,"[totk] mouse %s\n",want?"held by the window (key 7, or Command-Tab, lets it go)":"let go");
}
@interface TOTKShortcutHelp:NSView
@property(strong) NSTextField *label;
@property(strong) NSTimer *timer;
@property NSSize textSize;
-(void)position;
-(void)refresh;
@end
/* Compact HUD (default): one small box in the window's top-right corner with the FPS, shader and load lines (published by
   gfx/nvn/fps_overlay.c, refreshed twice a second) above the shortcuts. TOTK_HUD=corners: the lines stay in the picture's
   corners and this is the larger centred shortcut box. */
@implementation TOTKShortcutHelp
/* Key 6 (runtime/gamepad.m): the controller type; auto says what it takes the connected controller for. */
static NSString *pad_type_text(void){
 static const char *const names[GAMEPAD_TYPE_COUNT]={NULL,"Xbox","PlayStation","Switch"};
 int detected=-1,type=runtime_gamepad_type(&detected);
 if(type>GAMEPAD_TYPE_AUTO&&type<GAMEPAD_TYPE_COUNT)return @(names[type]);
 if(detected>GAMEPAD_TYPE_AUTO&&detected<GAMEPAD_TYPE_COUNT)return [NSString stringWithFormat:@(TOTK_UI("自动（%s）","auto (%s)")),names[detected]];
 return @(TOTK_UI("自动（未接手柄）","auto (no controller)"));
}
static NSString *shortcut_text(void){
 const char *interp;
 switch(mfx_enabled()){
  case MFX_30:interp="30+30";break;
  case MFX_HALF:interp=TOTK_UI("刷新率一半","half refresh rate");break;
  case MFX_MAX:interp=TOTK_UI("不限帧","unlimited");break;
  default:interp=TOTK_UI("关闭","off");break;
 }
 uint64_t size=runtime_output_size_current();unsigned w=(uint32_t)size,h=(uint32_t)(size>>32);
 NSString *picture;
 if(mfxup_output_enabled())picture=@"MetalFX 2K";
 else if(w==2560&&h==1440)picture=@(TOTK_UI("原生 2K","native 2K"));
 else if(w!=1920||h!=1080)picture=[NSString stringWithFormat:@(TOTK_UI("原生 %u×%u","native %u×%u")),w,h];
 else picture=@(TOTK_UI("关闭","off"));
 /* key 4 (runtime/aspect_patch.h): 16:9 -> fit to the window -> 21:9 (or TOTK_ASPECT's ratio) */
 int step=runtime_aspect_step();float ar=runtime_aspect_now();
 NSString *ratio=!ar?@"16:9":fabsf(ar*9-21)<0.05f?@"21:9":[NSString stringWithFormat:@"%.2f:1",ar];
 NSString *shape=step==1?[NSString stringWithFormat:@(TOTK_UI("适配窗口 %@","fit to window %@")),ratio]:step==2?ratio:@"16:9";
 if(step<0)shape=@(TOTK_UI("本游戏暂不支持","not available in this game"));   /* runtime_aspect_step -1: this game version has no aspect sites */
 return [NSString stringWithFormat:@(TOTK_UI("快捷键说明\n1  提示：全部 → 只显示 FPS → 隐藏\n2  补帧：当前 %@（按键切换）\n3  画质：当前 %@（按键切换）\n4  画面比例：当前 %@（按键切换）\n5  边缘平滑（MetalFX 时间性）：%@\n6  手柄类型：当前 %@（按键切换）\n7  鼠标操作：当前 %@（按键切换）\n8  Amiibo：浏览图库与奖励","Shortcuts\n1  Overlays: all → FPS only → off\n2  Interpolation: %@ (current; press to cycle)\n3  Picture: %@ (current; press to cycle)\n4  Aspect ratio: %@ (current; press to cycle)\n5  Edge smoothing (MetalFX Temporal): %@\n6  Controller type: %@ (current; press to cycle)\n7  Mouse: %@ (current; press to switch)\n8  Amiibo: browse the library and its rewards")),[NSString stringWithUTF8String:interp],picture,shape,
  taa_enabled()?(taa_effective()?@(TOTK_UI("开","on")):@(TOTK_UI("开（未生效）","on (not in effect)"))):@(TOTK_UI("关","off")),pad_type_text(),
  runtime_mouse_enabled()?@(TOTK_UI("开（视角、按键，⌘Tab 释放指针）","on (camera, buttons; Command-Tab frees the pointer)")):@(TOTK_UI("关","off"))];
}
-(instancetype)initWithFrame:(NSRect)frame{if((self=[super initWithFrame:frame])){int compact=hud_compact();self.wantsLayer=YES;self.layer.backgroundColor=[NSColor colorWithCalibratedWhite:0.04 alpha:compact?0.72:0.86].CGColor;self.layer.cornerRadius=compact?7:14;self.layer.borderWidth=1;self.layer.borderColor=[NSColor colorWithCalibratedWhite:1 alpha:compact?0.14:0.2].CGColor;
 self.label=[NSTextField labelWithString:shortcut_text()];self.label.font=[NSFont systemFontOfSize:17 weight:NSFontWeightMedium];self.label.textColor=NSColor.whiteColor;self.label.alignment=NSTextAlignmentCenter;self.label.maximumNumberOfLines=0;self.label.lineBreakMode=NSLineBreakByWordWrapping;self.label.frame=NSInsetRect(self.bounds,20,18);self.label.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[self addSubview:self.label];
 if(compact){self.label.alignment=NSTextAlignmentLeft;self.label.lineBreakMode=NSLineBreakByClipping;}
 [self refresh];__weak TOTKShortcutHelp *weak=self;self.timer=[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t){(void)t;[weak refresh];}];}return self;}
-(void)refresh{
 if(!hud_compact()){self.label.stringValue=shortcut_text();return;}
 NSFont *mono=[NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightMedium],*small=[NSFont systemFontOfSize:10];
 NSColor *green=[NSColor colorWithCalibratedRed:80/255.0 green:1 blue:120/255.0 alpha:1],*yellow=[NSColor colorWithCalibratedRed:1 green:230/255.0 blue:40/255.0 alpha:1];
 NSMutableAttributedString *a=[NSMutableAttributedString new];
 int full=fps_overlay_full_hud();   // key 1 minimal: the FPS line (line 0) only; the others keep their last text, so skip them
 for(int i=0;i<4;i++){char t[128];int hl=0;if((!full&&i!=0)||!hud_snapshot(i,t,sizeof t,&hl))continue;   // FPS, shaders, render pipelines, load
  [a appendAttributedString:[[NSAttributedString alloc] initWithString:[([NSString stringWithUTF8String:t] ?: @"") stringByAppendingString:@"\n"] attributes:@{NSFontAttributeName:mono,NSForegroundColorAttributeName:hl?yellow:green}]];}
 if(!full){if(a.length)[a deleteCharactersInRange:NSMakeRange(a.length-1,1)];   // no empty line under the single FPS line
  else [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"FPS --" attributes:@{NSFontAttributeName:mono,NSForegroundColorAttributeName:green}]];}
 else if(a.length){NSMutableParagraphStyle *gap=[NSMutableParagraphStyle new];gap.paragraphSpacingBefore=4;
  [a appendAttributedString:[[NSAttributedString alloc] initWithString:shortcut_text() attributes:@{NSFontAttributeName:small,NSForegroundColorAttributeName:[NSColor colorWithCalibratedWhite:0.75 alpha:1],NSParagraphStyleAttributeName:gap}]];}
 else [a appendAttributedString:[[NSAttributedString alloc] initWithString:shortcut_text() attributes:@{NSFontAttributeName:small,NSForegroundColorAttributeName:[NSColor colorWithCalibratedWhite:0.75 alpha:1]}]];
 if([a isEqualToAttributedString:self.label.attributedStringValue])return;
 self.label.attributedStringValue=a;NSSize z=[self.label sizeThatFits:NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX)];self.textSize=NSMakeSize(ceil(z.width),ceil(z.height));[self position];}
-(NSView *)hitTest:(NSPoint)p{(void)p;return nil;}
-(void)viewDidMoveToSuperview{[super viewDidMoveToSuperview];[self position];}
-(void)layout{[super layout];[self position];}
-(void)position{if(!self.superview)return;NSRect f,in;
 if(hud_compact()){CGFloat w=self.textSize.width+16,h=self.textSize.height+10,m=10;f=NSMakeRect(floor(self.superview.bounds.size.width-w-m),floor(self.superview.bounds.size.height-h-m),w,h);in=NSMakeRect(8,5,self.textSize.width,self.textSize.height);}
 else{CGFloat w=MIN(560,MAX(280,self.superview.bounds.size.width-40)),h=240;f=NSMakeRect(floor((self.superview.bounds.size.width-w)/2),floor((self.superview.bounds.size.height-h)/2),w,h);in=NSInsetRect(NSMakeRect(0,0,w,h),20,18);}
 if(!NSEqualRects(self.frame,f))self.frame=f;self.label.frame=in;}
@end

/* ---------- amiibo browser (key 8) ----------
   The key-8 menu: every NTAG215 dump in the player's library as a card with the figure's
   own picture, and the rewards that figure gives in this game and in the other one.
   The dumps are the source of truth (only files that exist now are offered); the names,
   pictures and rewards come from assets/amiibo next to the game binary:
     catalog.json  id -> name/series (generated by scripts/amiibo_library.py)
     rewards.json  curated BotW/TotK rewards (scripts/amiibo_rewards.py)
     thumbs/<id>.png  the physical figure, reduced to card size
   Selecting a card writes amiibo.txt, the same file the key-8 file picker wrote, and the
   next amiibo rune scan presents that dump. The menu is ordinary AppKit views on top of
   the game picture, so it also works in full screen. */
#include "amiibo_library.h"   /* the catalog, rewards, language and library scan, shared with the iOS menu */

static NSImage *totk_amiibo_picture(NSString *amiibo_id) {
    static NSCache<NSString *, NSImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 400; });
    if (!amiibo_id.length) return nil;
    NSImage *image = [cache objectForKey:amiibo_id];
    if (image) return image;
    NSString *path = [NSString stringWithFormat:@"%@/thumbs/%@.png", totk_amiibo_assets(), [amiibo_id substringFromIndex:2]];
    image = [[NSImage alloc] initWithContentsOfFile:path];
    if (!image) image = [NSImage imageWithSystemSymbolName:@"questionmark.square.dashed" accessibilityDescription:nil];
    if (image) [cache setObject:image forKey:amiibo_id];
    return image;
}

@interface TOTKAmiiboCard : NSCollectionViewItem
@property(nonatomic, strong) NSView *card;
@property(nonatomic, strong) NSImageView *thumb;
@property(nonatomic, strong) NSTextField *nameLabel;
@property(nonatomic, strong) NSTextField *seriesLabel;
@property(nonatomic, strong) NSTextField *activeBadge;
@property(nonatomic, assign) BOOL active;
- (void)configure:(NSDictionary *)item image:(NSImage *)image;
- (void)applyStyle;
@end

@implementation TOTKAmiiboCard
- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 120, 170)];
    root.wantsLayer = YES;
    self.view = root;
    self.card = [[NSView alloc] initWithFrame:NSMakeRect(1, 1, 118, 168)];
    self.card.wantsLayer = YES;
    self.card.layer.cornerRadius = 10;
    self.card.layer.borderWidth = 1;
    [root addSubview:self.card];
    self.thumb = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 40, 104, 116)];
    self.thumb.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.thumb.wantsLayer = YES;
    self.thumb.layer.cornerRadius = 8;
    self.thumb.layer.masksToBounds = YES;
    self.thumb.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1 alpha:0.035].CGColor;
    self.thumb.contentTintColor = [NSColor colorWithCalibratedWhite:0.42 alpha:1];
    [self.card addSubview:self.thumb];
    self.nameLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(5, 22, 110, 28)];
    self.nameLabel.bezeled = NO; self.nameLabel.drawsBackground = NO; self.nameLabel.editable = NO; self.nameLabel.selectable = NO;
    self.nameLabel.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold];
    self.nameLabel.alignment = NSTextAlignmentCenter;
    self.nameLabel.maximumNumberOfLines = 2;
    self.nameLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [self.card addSubview:self.nameLabel];
    self.seriesLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(5, 6, 110, 12)];
    self.seriesLabel.bezeled = NO; self.seriesLabel.drawsBackground = NO; self.seriesLabel.editable = NO; self.seriesLabel.selectable = NO;
    self.seriesLabel.font = [NSFont systemFontOfSize:8.5];
    self.seriesLabel.alignment = NSTextAlignmentCenter;
    self.seriesLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.card addSubview:self.seriesLabel];
    self.activeBadge = [NSTextField labelWithString:@"\u2713"];
    self.activeBadge.font = [NSFont boldSystemFontOfSize:12];
    self.activeBadge.alignment = NSTextAlignmentCenter;
    self.activeBadge.frame = NSMakeRect(98, 150, 16, 16);
    [self.card addSubview:self.activeBadge];
}
- (void)configure:(NSDictionary *)item image:(NSImage *)image {
    self.thumb.image = image;
    self.nameLabel.stringValue = item[@"name"] ?: @"";
    self.seriesLabel.stringValue = item[@"series"] ?: @"";
    self.active = [item[@"active"] boolValue];
    self.activeBadge.hidden = !self.active;
    [self applyStyle];
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.thumb.image = nil;
    self.nameLabel.stringValue = @"";
    self.seriesLabel.stringValue = @"";
    self.activeBadge.hidden = YES;
    self.active = NO;
}
- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    [self applyStyle];
}
- (void)applyStyle {
    NSColor *accent = [NSColor colorWithCalibratedRed:0.36 green:0.66 blue:1 alpha:1];
    NSColor *green = [NSColor colorWithCalibratedRed:0.42 green:0.88 blue:0.58 alpha:1];
    NSColor *border = [NSColor colorWithCalibratedWhite:1 alpha:0.08];
    self.card.layer.backgroundColor = (self.selected ? [NSColor colorWithCalibratedRed:0.11 green:0.16 blue:0.23 alpha:1]
                                                     : [NSColor colorWithCalibratedRed:0.075 green:0.085 blue:0.10 alpha:1]).CGColor;
    self.card.layer.borderColor = (self.selected ? accent : self.active ? green : border).CGColor;
    self.card.layer.borderWidth = self.selected ? 2 : 1;
    self.nameLabel.textColor = self.active ? green : [NSColor colorWithCalibratedWhite:0.94 alpha:1];
    self.seriesLabel.textColor = [NSColor colorWithCalibratedWhite:0.56 alpha:1];
    self.activeBadge.textColor = green;
}
@end

@interface TOTKAmiiboBrowser : NSView <NSCollectionViewDataSource, NSCollectionViewDelegate, NSTextFieldDelegate>
@property(nonatomic, strong) NSView *panel;
@property(nonatomic, strong) NSTextField *titleLabel, *subtitleLabel;
@property(nonatomic, strong) NSSearchField *search;
@property(nonatomic, strong) NSButton *closeButton, *libraryButton;
@property(nonatomic, strong) NSSegmentedControl *languageControl;
@property(nonatomic, strong) NSPopUpButton *gameFilter;
@property(nonatomic, strong) NSScrollView *collectionScroll;
@property(nonatomic, strong) NSCollectionView *collection;
@property(nonatomic, strong) NSView *detailPanel;
@property(nonatomic, strong) NSImageView *detailImage;
@property(nonatomic, strong) NSTextField *detailTitle, *detailSeries, *detailID, *detailPath;
@property(nonatomic, strong) NSScrollView *rewardScroll;
@property(nonatomic, strong) NSTextView *rewardText;
@property(nonatomic, strong) NSButton *useButton, *browseButton, *revealButton;
@property(nonatomic, strong) NSTextField *emptyLabel;
@property(nonatomic, strong) NSArray<NSDictionary *> *items, *shown;
@property(nonatomic, assign) NSInteger selectedIndex;
@property(nonatomic, strong) NSString *libraryPath, *gameName, *gameVersion, *gameKey, *baseSubtitle;
@property(nonatomic, strong) id keyMonitor;
@property(nonatomic, copy) void (^didClose)(void);
@property(nonatomic, assign) BOOL closed;
- (void)setLanguage:(NSString *)code;
@end

@implementation TOTKAmiiboBrowser
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0.58].CGColor;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        self.gameName = @GAME_NAME;
        self.gameVersion = @TOTK_GAME_VERSION;
        self.gameKey = totk_amiibo_game_key();
        self.selectedIndex = -1;
        [self build];
        [self scan];
    }
    return self;
}
- (BOOL)isFlipped { return NO; }
- (void)build {
    self.panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 700)];
    self.panel.wantsLayer = YES;
    self.panel.layer.cornerRadius = 18;
    self.panel.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.055 green:0.062 blue:0.075 alpha:0.985].CGColor;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = [NSColor colorWithCalibratedWhite:1 alpha:0.14].CGColor;
    self.panel.layer.shadowColor = NSColor.blackColor.CGColor;
    self.panel.layer.shadowOpacity = 0.55;
    self.panel.layer.shadowRadius = 34;
    self.panel.layer.shadowOffset = NSMakeSize(0, -10);
    [self addSubview:self.panel];

    self.titleLabel = [NSTextField labelWithString:@"Amiibo"];
    self.titleLabel.font = [NSFont systemFontOfSize:24 weight:NSFontWeightSemibold];
    self.titleLabel.textColor = NSColor.whiteColor;
    [self.panel addSubview:self.titleLabel];
    self.subtitleLabel = [NSTextField labelWithString:@""];
    self.subtitleLabel.font = [NSFont systemFontOfSize:11];
    self.subtitleLabel.textColor = [NSColor colorWithCalibratedWhite:0.58 alpha:1];
    self.subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.panel addSubview:self.subtitleLabel];

    self.closeButton = [NSButton buttonWithTitle:@"\u2715" target:self action:@selector(close)];
    self.closeButton.bordered = NO;
    self.closeButton.font = [NSFont systemFontOfSize:17 weight:NSFontWeightMedium];
    self.closeButton.contentTintColor = [NSColor colorWithCalibratedWhite:0.75 alpha:1];
    [self.panel addSubview:self.closeButton];
    self.search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 250, 28)];
    self.search.placeholderString = totk_amiibo_ui(@"Buscar nombre, serie o archivo", @"Search name, series or file");
    self.search.sendsSearchStringImmediately = YES;
    self.search.target = self;
    self.search.action = @selector(searchChanged:);
    [self.panel addSubview:self.search];
    self.libraryButton = [NSButton buttonWithTitle:totk_amiibo_ui(@"Biblioteca\u2026", @"Library\u2026") target:self action:@selector(browseLibrary)];
    self.libraryButton.bezelStyle = NSBezelStyleRounded;
    self.libraryButton.font = [NSFont systemFontOfSize:11];
    [self.panel addSubview:self.libraryButton];
    self.languageControl = [NSSegmentedControl segmentedControlWithLabels:@[@"ES", @"EN"]
                                                             trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                   target:self action:@selector(languageChanged:)];
    self.languageControl.segmentStyle = NSSegmentStyleRounded;
    self.languageControl.selectedSegment = [totk_amiibo_language_code() isEqualToString:@"en"] ? 1 : 0;
    [self.panel addSubview:self.languageControl];
    self.gameFilter = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 116, 26) pullsDown:NO];
    self.gameFilter.font = [NSFont systemFontOfSize:11];
    [self.gameFilter addItemsWithTitles:@[totk_amiibo_ui(@"Todos", @"All"), @"BotW", @"TotK"]];
    self.gameFilter.target = self;
    self.gameFilter.action = @selector(gameFilterChanged:);
    [self.panel addSubview:self.gameFilter];

    self.collectionScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 600, 500)];
    self.collectionScroll.wantsLayer = YES;
    self.collectionScroll.layer.cornerRadius = 12;
    self.collectionScroll.layer.borderWidth = 1;
    self.collectionScroll.layer.borderColor = [NSColor colorWithCalibratedWhite:1 alpha:0.07].CGColor;
    self.collectionScroll.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.035 green:0.04 blue:0.05 alpha:1].CGColor;
    self.collectionScroll.drawsBackground = NO;
    self.collectionScroll.hasVerticalScroller = YES;
    self.collectionScroll.autohidesScrollers = YES;
    self.collectionScroll.borderType = NSNoBorder;
    [self.panel addSubview:self.collectionScroll];

    NSCollectionViewFlowLayout *flow = [NSCollectionViewFlowLayout new];
    flow.itemSize = NSMakeSize(120, 170);
    flow.minimumInteritemSpacing = 12;
    flow.minimumLineSpacing = 12;
    flow.sectionInset = NSEdgeInsetsMake(10, 10, 10, 10);
    self.collection = [[NSCollectionView alloc] initWithFrame:NSMakeRect(0, 0, 600, 500)];
    self.collection.collectionViewLayout = flow;
    self.collection.dataSource = self;
    self.collection.delegate = self;
    self.collection.selectable = YES;
    self.collection.allowsMultipleSelection = NO;
    self.collection.allowsEmptySelection = YES;
    self.collection.backgroundColors = @[NSColor.clearColor];
    [self.collection registerClass:TOTKAmiiboCard.class forItemWithIdentifier:@"amiibo"];
    NSClickGestureRecognizer *doubleClick = [[NSClickGestureRecognizer alloc] initWithTarget:self action:@selector(doubleClick:)];
    doubleClick.numberOfClicksRequired = 2;
    [self.collection addGestureRecognizer:doubleClick];
    self.collectionScroll.documentView = self.collection;

    self.emptyLabel = [NSTextField labelWithString:@""];
    self.emptyLabel.font = [NSFont systemFontOfSize:14];
    self.emptyLabel.textColor = [NSColor colorWithCalibratedWhite:0.6 alpha:1];
    self.emptyLabel.alignment = NSTextAlignmentCenter;
    self.emptyLabel.maximumNumberOfLines = 0;
    self.emptyLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.emptyLabel.hidden = YES;
    [self.panel addSubview:self.emptyLabel];

    self.detailPanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 500)];
    self.detailPanel.wantsLayer = YES;
    self.detailPanel.layer.cornerRadius = 12;
    self.detailPanel.layer.borderWidth = 1;
    self.detailPanel.layer.borderColor = [NSColor colorWithCalibratedWhite:1 alpha:0.08].CGColor;
    self.detailPanel.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.065 green:0.073 blue:0.088 alpha:1].CGColor;
    [self.panel addSubview:self.detailPanel];
    self.detailImage = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 150, 181)];
    self.detailImage.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.detailImage.wantsLayer = YES;
    self.detailImage.layer.cornerRadius = 10;
    self.detailImage.layer.masksToBounds = YES;
    self.detailImage.layer.backgroundColor = [NSColor colorWithCalibratedWhite:1 alpha:0.035].CGColor;
    self.detailImage.contentTintColor = [NSColor colorWithCalibratedWhite:0.45 alpha:1];
    [self.detailPanel addSubview:self.detailImage];
    self.detailTitle = [NSTextField labelWithString:@""];
    self.detailTitle.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    self.detailTitle.textColor = NSColor.whiteColor;
    self.detailTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.detailPanel addSubview:self.detailTitle];
    self.detailSeries = [NSTextField labelWithString:@""];
    self.detailSeries.font = [NSFont systemFontOfSize:11];
    self.detailSeries.textColor = [NSColor colorWithCalibratedWhite:0.62 alpha:1];
    self.detailSeries.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.detailPanel addSubview:self.detailSeries];
    self.detailID = [NSTextField labelWithString:@""];
    self.detailID.font = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightRegular];
    self.detailID.textColor = [NSColor colorWithCalibratedWhite:0.48 alpha:1];
    self.detailID.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.detailPanel addSubview:self.detailID];
    self.detailPath = [NSTextField labelWithString:@""];
    self.detailPath.font = [NSFont systemFontOfSize:9.5];
    self.detailPath.textColor = [NSColor colorWithCalibratedWhite:0.52 alpha:1];
    self.detailPath.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.detailPath.maximumNumberOfLines = 2;
    [self.detailPanel addSubview:self.detailPath];

    self.rewardScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 372, 200)];
    self.rewardScroll.drawsBackground = NO;
    self.rewardScroll.hasVerticalScroller = YES;
    self.rewardScroll.autohidesScrollers = YES;
    self.rewardScroll.borderType = NSNoBorder;
    [self.detailPanel addSubview:self.rewardScroll];
    self.rewardText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 372, 200)];
    self.rewardText.editable = NO;
    self.rewardText.selectable = YES;
    self.rewardText.drawsBackground = NO;
    self.rewardText.richText = YES;
    self.rewardText.textContainerInset = NSMakeSize(2, 2);
    self.rewardText.textContainer.widthTracksTextView = YES;
    self.rewardText.textContainer.heightTracksTextView = NO;
    self.rewardText.minSize = NSMakeSize(0, 0);
    self.rewardText.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    self.rewardText.verticallyResizable = YES;
    self.rewardText.horizontallyResizable = NO;
    self.rewardText.autoresizingMask = NSViewWidthSizable;
    self.rewardScroll.documentView = self.rewardText;

    self.useButton = [NSButton buttonWithTitle:totk_amiibo_ui(@"Usar este amiibo", @"Use this amiibo") target:self action:@selector(useSelected)];
    self.useButton.bezelStyle = NSBezelStyleRounded;
    self.useButton.bezelColor = [NSColor colorWithCalibratedRed:0.28 green:0.55 blue:0.95 alpha:1];
    self.useButton.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    self.useButton.keyEquivalent = @"\r";
    [self.detailPanel addSubview:self.useButton];
    self.browseButton = [NSButton buttonWithTitle:totk_amiibo_ui(@"Elegir .bin\u2026", @"Choose .bin\u2026") target:self action:@selector(browse)];
    self.browseButton.bezelStyle = NSBezelStyleRounded;
    self.browseButton.font = [NSFont systemFontOfSize:10.5];
    [self.detailPanel addSubview:self.browseButton];
    self.revealButton = [NSButton buttonWithTitle:totk_amiibo_ui(@"Mostrar en Finder", @"Show in Finder") target:self action:@selector(reveal)];
    self.revealButton.bezelStyle = NSBezelStyleRounded;
    self.revealButton.font = [NSFont systemFontOfSize:10.5];
    [self.detailPanel addSubview:self.revealButton];
}
- (void)layout {
    [super layout];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    CGFloat pw = MIN(1320, MAX(760, W - 64));
    CGFloat ph = MIN(820, MAX(560, H - 64));
    self.panel.frame = NSMakeRect(floor((W - pw) / 2), floor((H - ph) / 2), pw, ph);
    CGFloat header = 70;
    self.titleLabel.frame = NSMakeRect(24, ph - 45, 330, 29);
    CGFloat right = pw - 22;
    CGFloat searchX = right - 24 - 12 - 250;
    CGFloat libraryX = searchX - 8 - 92;
    CGFloat languageX = libraryX - 8 - 76;
    CGFloat filterX = languageX - 8 - 116;
    self.subtitleLabel.frame = NSMakeRect(24, ph - 64, MAX(96, filterX - 24 - 12), 16);
    self.closeButton.frame = NSMakeRect(right - 24, ph - 47, 24, 24);
    self.search.frame = NSMakeRect(searchX, ph - 45, 250, 28);
    self.libraryButton.frame = NSMakeRect(libraryX, ph - 43, 92, 24);
    self.languageControl.frame = NSMakeRect(languageX, ph - 45, 76, 28);
    self.gameFilter.frame = NSMakeRect(filterX, ph - 44, 116, 26);
    CGFloat contentY = 16, contentH = ph - header - 16;
    CGFloat detailW = 400;
    CGFloat leftW = pw - 20 - 20 - detailW - 16;
    self.collectionScroll.frame = NSMakeRect(20, contentY, MAX(200, leftW), contentH);
    self.detailPanel.frame = NSMakeRect(pw - 20 - detailW, contentY, detailW, contentH);
    [self layoutDetail:contentH];
    [self layoutCollection];
    CGFloat emptyW = self.collectionScroll.frame.size.width - 40;
    self.emptyLabel.frame = NSMakeRect(self.collectionScroll.frame.origin.x + 20, contentY + contentH / 2 - 40, emptyW, 80);
}
- (void)layoutDetail:(CGFloat)h {
    CGFloat imageH = MIN(181, MAX(120, h * 0.27));
    CGFloat imageW = imageH * 150.0 / 181.0;
    self.detailImage.frame = NSMakeRect(floor((400 - imageW) / 2), h - 16 - imageH, imageW, imageH);
    CGFloat y = h - 16 - imageH - 8;
    self.detailTitle.frame = NSMakeRect(18, y - 26, 364, 26);
    y -= 28;
    self.detailSeries.frame = NSMakeRect(18, y - 17, 364, 17);
    y -= 19;
    self.detailID.frame = NSMakeRect(18, y - 15, 364, 15);
    y -= 17;
    self.detailPath.frame = NSMakeRect(18, y - 30, 364, 30);
    self.useButton.frame = NSMakeRect(18, 16, 364, 34);
    self.browseButton.frame = NSMakeRect(18, 54, 176, 26);
    self.revealButton.frame = NSMakeRect(206, 54, 176, 26);
    CGFloat rewardBottom = 90;
    CGFloat rewardTop = y - 38;
    self.rewardScroll.frame = NSMakeRect(14, rewardBottom, 372, MAX(60, rewardTop - rewardBottom));
    [self resizeRewardText];
}
- (void)layoutCollection {
    NSSize view = self.collectionScroll.contentSize;
    if (view.width < 1) view.width = self.collectionScroll.frame.size.width;
    [self.collection.collectionViewLayout invalidateLayout];
    [self.collection layoutSubtreeIfNeeded];
    NSSize content = self.collection.collectionViewLayout.collectionViewContentSize;
    self.collection.frame = NSMakeRect(0, 0, view.width, MAX(content.height, view.height));
}
- (void)resizeRewardText {
    NSSize view = self.rewardScroll.contentSize;
    if (view.width < 1) view.width = self.rewardScroll.frame.size.width;
    [self.rewardText.layoutManager ensureLayoutForTextContainer:self.rewardText.textContainer];
    NSRect used = [self.rewardText.layoutManager usedRectForTextContainer:self.rewardText.textContainer];
    self.rewardText.frame = NSMakeRect(0, 0, view.width, MAX(view.height, used.size.height + 10));
}
- (void)updateBaseSubtitle {
    NSInteger special = 0;
    for (NSDictionary *item in self.items) if ([item[@"rank"] integerValue] >= 2) special++;
    if (![NSFileManager.defaultManager fileExistsAtPath:self.libraryPath]) {
        self.baseSubtitle = [NSString stringWithFormat:@"%@ %@  \u00b7  %@",
                             self.gameName, self.gameVersion, totk_amiibo_ui(@"biblioteca no encontrada", @"library not found")];
    } else {
        NSString *counts = totk_amiibo_ui(
            [NSString stringWithFormat:@"%lu figuras  \u00b7  %ld con recompensas \u00fanicas",
             (unsigned long)self.items.count, (long)special],
            [NSString stringWithFormat:@"%lu figures  \u00b7  %ld with unique rewards",
             (unsigned long)self.items.count, (long)special]);
        self.baseSubtitle = [NSString stringWithFormat:@"%@ %@  \u00b7  %@", self.gameName, self.gameVersion, counts];
    }
}
- (void)scan {
    self.libraryPath = totk_amiibo_library();
    self.items = totk_amiibo_scan(self.libraryPath);
    [self updateBaseSubtitle];
    [self refresh];
}
- (void)refresh {
    NSString *keep = [self selectedItem][@"path"];
    NSString *query = totk_amiibo_trim(self.search.stringValue).lowercaseString;
    NSInteger filter = self.gameFilter.indexOfSelectedItem;
    BOOL onlyBotW = filter == 1;
    BOOL onlyTotK = filter == 2;
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    for (NSDictionary *item in self.items) {
        if (onlyBotW && ![item[@"botw"] boolValue]) continue;
        if (onlyTotK && ![item[@"totk"] boolValue]) continue;
        if (query.length) {
            NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@ %@", item[@"name"], item[@"series"], item[@"relative"], item[@"id"]].lowercaseString;
            if ([haystack rangeOfString:query].location == NSNotFound) continue;
        }
        [shown addObject:item];
    }
    self.shown = shown;
    [self.collection reloadData];
    [self layoutCollection];
    NSInteger index = -1;
    if (keep.length) {
        for (NSUInteger i = 0; i < shown.count; i++) {
            if ([shown[i][@"path"] isEqualToString:keep]) { index = (NSInteger)i; break; }
        }
    }
    if (index < 0 && shown.count) index = 0;
    self.selectedIndex = index;
    if (index >= 0) {
        NSIndexPath *path = [NSIndexPath indexPathForItem:index inSection:0];
        [self.collection selectItemsAtIndexPaths:[NSSet setWithObject:path] scrollPosition:NSCollectionViewScrollPositionTop];
    }
    [self updateDetail];
    [self updateEmptyState];
    if (query.length) {
        self.subtitleLabel.stringValue = [NSString stringWithFormat:
            totk_amiibo_ui(@"%lu de %lu figuras coinciden con \u201c%@\u201d", @"%lu of %lu figures match \u201c%@\u201d"),
            (unsigned long)shown.count, (unsigned long)self.items.count, query];
    } else if (filter > 0) {
        NSString *game = filter == 1 ? @"BotW" : @"TotK";
        self.subtitleLabel.stringValue = [NSString stringWithFormat:
            totk_amiibo_ui(@"%lu de %lu figuras compatibles con %@", @"%lu of %lu figures compatible with %@"),
            (unsigned long)shown.count, (unsigned long)self.items.count, game];
    } else {
        self.subtitleLabel.stringValue = self.baseSubtitle ?: @"";
    }
}
- (void)updateEmptyState {
    if (self.shown.count) { self.emptyLabel.hidden = YES; return; }
    self.emptyLabel.hidden = NO;
    if (self.items.count == 0) {
        if (![NSFileManager.defaultManager fileExistsAtPath:self.libraryPath]) {
            self.emptyLabel.stringValue = [NSString stringWithFormat:
                totk_amiibo_ui(@"No se encontró la biblioteca de amiibo:\n%@\n\nConectá el SSD o elegí otra carpeta con Biblioteca\u2026",
                                @"Amiibo library not found:\n%@\n\nConnect the SSD or choose a folder with Library\u2026"),
                self.libraryPath];
        } else {
            self.emptyLabel.stringValue = [NSString stringWithFormat:
                totk_amiibo_ui(@"No hay archivos .bin en:\n%@", @"No .bin dumps in:\n%@"), self.libraryPath];
        }
    } else if (self.gameFilter.indexOfSelectedItem > 0) {
        NSString *game = self.gameFilter.indexOfSelectedItem == 1 ? @"BotW" : @"TotK";
        self.emptyLabel.stringValue = [NSString stringWithFormat:
            totk_amiibo_ui(@"No hay figuras compatibles con %@ en la biblioteca.", @"No figure in the library is compatible with %@."), game];
    } else {
        self.emptyLabel.stringValue = [NSString stringWithFormat:
            totk_amiibo_ui(@"Ningún amiibo coincide con \u201c%@\u201d", @"No amiibo matches \u201c%@\u201d"), self.search.stringValue];
    }
}
- (NSDictionary *)selectedItem {
    if (self.selectedIndex < 0 || self.selectedIndex >= (NSInteger)self.shown.count) return nil;
    return self.shown[(NSUInteger)self.selectedIndex];
}
- (void)searchChanged:(id)sender {
    (void)sender;
    [self refresh];
}
- (void)gameFilterChanged:(id)sender {
    (void)sender;
    [self refresh];
}
- (void)languageChanged:(NSSegmentedControl *)sender {
    [self setLanguage:sender.selectedSegment == 1 ? @"en" : @"es"];
}
- (void)setLanguage:(NSString *)code {
    totk_amiibo_set_language(code);
    self.languageControl.selectedSegment = [totk_amiibo_language_code() isEqualToString:@"en"] ? 1 : 0;
    [self applyLanguage];
}
- (void)applyLanguage {
    self.search.placeholderString = totk_amiibo_ui(@"Buscar nombre, serie o archivo", @"Search name, series or file");
    self.libraryButton.title = totk_amiibo_ui(@"Biblioteca\u2026", @"Library\u2026");
    self.browseButton.title = totk_amiibo_ui(@"Elegir .bin\u2026", @"Choose .bin\u2026");
    self.revealButton.title = totk_amiibo_ui(@"Mostrar en Finder", @"Show in Finder");
    NSInteger selected = self.gameFilter.indexOfSelectedItem;
    if (selected < 0) selected = 0;
    [self.gameFilter removeAllItems];
    [self.gameFilter addItemsWithTitles:@[totk_amiibo_ui(@"Todos", @"All"), @"BotW", @"TotK"]];
    [self.gameFilter selectItemAtIndex:selected];
    [self updateBaseSubtitle];
    [self refresh];
}
- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView; (void)section;
    return (NSInteger)self.shown.count;
}
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
    TOTKAmiiboCard *card = (TOTKAmiiboCard *)[collectionView makeItemWithIdentifier:@"amiibo" forIndexPath:indexPath];
    NSDictionary *item = self.shown[(NSUInteger)indexPath.item];
    [card configure:item image:totk_amiibo_picture(item[@"id"])];
    return card;
}
- (void)collectionView:(NSCollectionView *)collectionView didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths {
    (void)collectionView;
    NSIndexPath *path = indexPaths.anyObject;
    if (!path) return;
    self.selectedIndex = path.item;
    [self updateDetail];
}
- (void)doubleClick:(NSClickGestureRecognizer *)gesture {
    NSPoint point = [gesture locationInView:self.collection];
    NSIndexPath *path = [self.collection indexPathForItemAtPoint:point];
    if (!path) return;
    self.selectedIndex = path.item;
    [self.collection selectItemsAtIndexPaths:[NSSet setWithObject:path] scrollPosition:NSCollectionViewScrollPositionNone];
    [self useSelected];
}
- (void)updateDetail {
    NSDictionary *item = [self selectedItem];
    if (!item) {
        self.detailTitle.stringValue = @"";
        self.detailSeries.stringValue = @"";
        self.detailID.stringValue = @"";
        self.detailPath.stringValue = @"";
        self.detailImage.image = nil;
        self.rewardText.string = @"";
        self.useButton.enabled = NO;
        self.useButton.title = totk_amiibo_ui(@"Usar este amiibo", @"Use this amiibo");
        return;
    }
    self.detailTitle.stringValue = item[@"name"];
    self.detailSeries.stringValue = item[@"series"];
    NSString *valid = [item[@"valid"] boolValue] ? totk_amiibo_ui(@"NTAG215 válido", @"valid NTAG215")
                                                 : totk_amiibo_ui(@"dump inválido", @"invalid dump");
    NSString *compatible = [item[@"compatible"] boolValue] ? totk_amiibo_ui(@"en este juego", @"in this game")
                                                            : totk_amiibo_ui(@"no está en este juego", @"not in this game");
    self.detailID.stringValue = [NSString stringWithFormat:@"%@  \u00b7  %@  \u00b7  %@  \u00b7  %lu bytes",
                                 item[@"id"], valid, compatible, (unsigned long)[item[@"size"] unsignedLongValue]];
    self.detailPath.stringValue = item[@"relative"];
    self.detailPath.toolTip = item[@"path"];
    self.detailImage.image = totk_amiibo_picture(item[@"id"]);
    self.useButton.enabled = [item[@"valid"] boolValue];
    self.useButton.title = [item[@"active"] boolValue]
        ? totk_amiibo_ui(@"Elegido para el próximo escaneo", @"Selected for next scan")
        : totk_amiibo_ui(@"Usar este amiibo", @"Use this amiibo");
    [self.rewardText.textStorage setAttributedString:[self rewardTextForItem:item]];
    [self resizeRewardText];
    [self.rewardText scrollRangeToVisible:NSMakeRange(0, 0)];
}
- (NSAttributedString *)rewardTextForItem:(NSDictionary *)item {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSDictionary<NSString *, NSFont *> *fonts = @{@"body": [NSFont systemFontOfSize:12], @"small": [NSFont systemFontOfSize:10],
        @"heading": [NSFont boldSystemFontOfSize:12.5], @"label": [NSFont systemFontOfSize:9.5 weight:NSFontWeightSemibold]};
    NSDictionary<NSString *, NSColor *> *colors = @{
        @"white": [NSColor colorWithCalibratedWhite:0.9 alpha:1], @"gray": [NSColor colorWithCalibratedWhite:0.62 alpha:1],
        @"faint": [NSColor colorWithCalibratedWhite:0.44 alpha:1],
        @"botw": [NSColor colorWithCalibratedRed:0.46 green:0.86 blue:0.62 alpha:1],
        @"totk": [NSColor colorWithCalibratedRed:0.98 green:0.8 blue:0.36 alpha:1],
        @"warn": [NSColor colorWithCalibratedRed:1 green:0.6 blue:0.36 alpha:1]};
    for (NSArray *segment in totk_amiibo_reward_segments(item, self.gameKey)) {   /* amiibo_library.h */
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.paragraphSpacingBefore = [segment[3] doubleValue];
        style.lineSpacing = 2;
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:segment[0] attributes:@{
            NSFontAttributeName: fonts[segment[1]], NSForegroundColorAttributeName: colors[segment[2]], NSParagraphStyleAttributeName: style}]];
    }
    return out;
}
- (void)installKeyMonitor {
    if (self.keyMonitor) [NSEvent removeMonitor:self.keyMonitor];
    __weak TOTKAmiiboBrowser *weak = self;
    self.keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        TOTKAmiiboBrowser *browser = weak;
        if (!browser) return event;
        /* A file panel or another window may be key over the browser; leave its keys alone. */
        if (browser.window != NSApp.keyWindow) return event;
        if (event.keyCode == 53) { [browser close]; return nil; }   /* Esc */
        if (event.keyCode == 36) { [browser useSelected]; return nil; }   /* Return */
        if (event.keyCode == 28) {   /* key 8 closes, unless it is being typed into the search field */
            NSResponder *first = browser.window.firstResponder;
            if (![first isKindOfClass:NSTextView.class]) { [browser close]; return nil; }
        }
        return event;
    }];
}
- (void)useSelected {
    NSDictionary *item = [self selectedItem];
    if (!item || ![item[@"valid"] boolValue]) { NSBeep(); return; }
    runtime_amiibo_set_path([item[@"path"] fileSystemRepresentation]);
    fprintf(stderr, "[totk] amiibo browser: selected %s\n", [item[@"path"] UTF8String]);
    [self close];
}
- (void)browse {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"bin"]];
    panel.allowsMultipleSelection = NO;
    panel.canChooseDirectories = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        runtime_amiibo_set_path(panel.URL.path.fileSystemRepresentation);
        [self close];
    }
}
- (void)browseLibrary {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        setting_write("amiibo-library.txt", panel.URL.path.fileSystemRepresentation, "amiibo library");
        [self scan];
    }
}
- (void)reveal {
    NSDictionary *item = [self selectedItem];
    if (item) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:item[@"path"]]]];
}
- (void)close {
    if (self.closed) return;
    self.closed = YES;
    if (self.keyMonitor) { [NSEvent removeMonitor:self.keyMonitor]; self.keyMonitor = nil; }
    [self removeFromSuperview];
    if (self.didClose) self.didClose();
    if (self.window) [self.window makeFirstResponder:self.window.contentView];
    runtime_input_clear();
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (!NSPointInRect(point, self.panel.frame)) [self close];
}
- (void)cancelOperation:(id)sender { (void)sender; [self close]; }
@end

static TOTKAmiiboBrowser *totk_amiibo_browser;

void runtime_amiibo_browser_present(void) {
    if (totk_amiibo_browser) { [totk_amiibo_browser close]; return; }
    if (!window) return;
    NSView *host = window.contentView;
    TOTKAmiiboBrowser *browser = [[TOTKAmiiboBrowser alloc] initWithFrame:host.bounds];
    browser.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    browser.didClose = ^{
        runtime_input_suspend(0);
        textEntryOpen = 0;
        front_mouse_update();
        [(TOTKInputView *)window.contentView setCursorAutoHideEnabled:(window.styleMask & NSWindowStyleMaskFullScreen) && window.isKeyWindow];
        totk_amiibo_browser = nil;
    };
    totk_amiibo_browser = browser;
    runtime_input_suspend(1);   /* the gamepad does not move Link behind the menu */
    textEntryOpen = 1;   /* let the pointer go while the menu is open */
    front_mouse_update();
    [(TOTKInputView *)host setCursorAutoHideEnabled:NO];
    [host addSubview:browser positioned:NSWindowAbove relativeTo:nil];
    [browser layoutSubtreeIfNeeded];
    [window makeFirstResponder:browser.collection];
    runtime_input_clear();
    [browser installKeyMonitor];
    browser.alphaValue = 0;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        (void)context;
        context.duration = 0.12;
        browser.animator.alphaValue = 1;
    } completionHandler:nil];
    fprintf(stderr, "[totk] amiibo browser: %lu dumps in %s\n", (unsigned long)browser.items.count, browser.libraryPath.UTF8String);
}

/* The live FPS in the menu bar: a menu of the game's own, after its app menu on the left, whose title is the frame rate
   ("60 FPS", "50+50 FPS" while frame interpolation shows generated frames), refreshed twice a second with the value the
   overlay uses. Part of the app's own menu bar, so macOS shows it whenever the game is in front (a status item next to
   the clock can be hidden by System Settings > Menu Bar). Independent of key 1; hidden in full screen with the menu bar.
   TOTK_MENUBAR_FPS=0 leaves the menu bar alone. */
extern int dm_gfx_fps_now(int *generated) __attribute__((weak_import));   // gfx/nvn/nvn_mtl.m (absent in tests)
static NSMenu *fpsMenu;static NSMenuItem *fpsMenuItem;static NSTimer *fpsTimer;
static int menubar_fps_enabled(void){const char *e=getenv("TOTK_MENUBAR_FPS");return !(e&&!strcmp(e,"0"));}
static void front_menubar_fps_add(NSMenu *bar){   // from front_install_menu
 if(!menubar_fps_enabled())return;
 fpsMenu=[[NSMenu alloc] initWithTitle:@"FPS --"];
 NSMenuItem *about=[[NSMenuItem alloc] initWithTitle:@(TOTK_UI("实时帧率（TOTK_MENUBAR_FPS=0 可隐藏）","Live frame rate (TOTK_MENUBAR_FPS=0 hides it)")) action:nil keyEquivalent:@""];
 about.enabled=NO;[fpsMenu addItem:about];fpsMenu.autoenablesItems=NO;
 fpsMenuItem=[[NSMenuItem alloc] initWithTitle:@"FPS --" action:nil keyEquivalent:@""];fpsMenuItem.submenu=fpsMenu;[bar addItem:fpsMenuItem];
}
/* TOTK_TITLE_FPS=1: the window title also ends in the frame rate ("Tears of the Kingdom  Mac — Ver. 1.4.3 — 60 FPS"),
   kept after whatever title the game set. Off by default: the menu bar already shows it. */
static int title_fps_enabled(void){const char *e=getenv("TOTK_TITLE_FPS");return e&&!strcmp(e,"1");}
static NSString *titleBase,*titleShown;
static void front_title_fps(NSString *fps){
 if(!title_fps_enabled()||!window)return;
 NSString *now=window.title;
 if(!titleShown||![now isEqualToString:titleShown])titleBase=now;   // the game changed its title: keep that one as the base
 titleShown=[NSString stringWithFormat:@"%@ — %@",titleBase,fps];
 if(![now isEqualToString:titleShown])window.title=titleShown;
}
static void front_menubar_fps(void){   // starts the refresh once the window exists
 if((!fpsMenu&&!title_fps_enabled())||fpsTimer)return;
 fpsTimer=[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t){(void)t;
  int gen=0,fps=dm_gfx_fps_now?dm_gfx_fps_now(&gen):-1;
  NSString *title=fps<0?@"FPS --":gen>0?[NSString stringWithFormat:@"%d+%d FPS",fps,gen]:[NSString stringWithFormat:@"%d FPS",fps];
  if(fpsMenu&&![fpsMenu.title isEqualToString:title]){fpsMenu.title=title;fpsMenuItem.title=title;}
  front_title_fps(title);}];
}
void runtime_shortcut_help_toggle(void){int mode=fps_overlay_toggle_hints();dispatch_async(dispatch_get_main_queue(), ^{   // key 1: all -> minimal (FPS only) -> off
 shortcutHelp.hidden=mode==0||(mode==2&&!hud_compact());[(TOTKShortcutHelp *)shortcutHelp refresh];});}   // mode 0 off, 2 minimal (fps_overlay.h HUD_MODE_*)
/* Key 8 (input.c, on the main queue because a script press can come from another thread): open the amiibo browser.
   A card writes the NTAG215 .bin dump the game scans as the amiibo into amiibo.txt next to controls.txt, read again at the
   next scan. The same key closes the browser. The define stops input.c's weak default from also defining the symbol in
   probes that include both files. */
#define RUNTIME_AMIIBO_PICK_IN_FRONTEND
void runtime_amiibo_pick(void){
 dispatch_async(dispatch_get_main_queue(), ^{runtime_amiibo_browser_present();});
}
/* The drawable follows the window's pixel size; the present pass scales the game picture (1920x1080 docked) into it and
   keeps 16:9 (black bars on other shapes), so a larger window or full screen shows the game at its own resolution instead
   of a fixed small drawable that the compositor stretches. */
/* TOTK_DRAWABLE_SCALE=<f> (test scripts only): the drawable is that many times the window's pixels and the window server
   scales it down for the screen. It lets a test exercise the 2K output path (a 2560x1440 picture) on a screen smaller than
   that (2026-10-17: the Mac reported a 1920x1080 display); the desktop launcher never sets it. */
static CGFloat drawable_scale(void){static CGFloat f=-1;if(f<0){const char *e=getenv("TOTK_DRAWABLE_SCALE");f=e?atof(e):1;if(f<0.25||f>4)f=1;}return f;}
static void front_sync_drawable(void){
 NSView *v=window.contentView;if(!v||!metalLayer)return;
 CGFloat s=window.backingScaleFactor>0?window.backingScaleFactor:1,ts=drawable_scale();CGSize px=CGSizeMake(round(v.bounds.size.width*s*ts),round(v.bounds.size.height*s*ts));
 if(px.width<1||px.height<1||CGSizeEqualToSize(metalLayer.drawableSize,px))return;
 metalLayer.contentsScale=s;metalLayer.drawableSize=px;fprintf(stderr,"[totk] window drawable %.0fx%.0f (scale %.0f)\n",px.width,px.height,s);runtime_aspect_view(px.width,px.height);
}
/* BotW key 4: the window takes the selected camera ratio. Keep the chosen height across toggles, even when a wide
   window has to shrink to fit the display; a manual resize establishes a new height. AppKit stays on the main queue. */
void runtime_front_resize_aspect(double ratio){
 if(!isfinite(ratio)||ratio<0.5||ratio>8)return;
 dispatch_async(dispatch_get_main_queue(), ^{
  if(!window||(window.styleMask&NSWindowStyleMaskFullScreen))return;
  NSScreen *screen=window.screen?:NSScreen.mainScreen;if(!screen)return;
  static NSSize lastSize;static CGFloat preferredHeight;
  NSRect oldFrame=window.frame;NSSize current=window.contentView.bounds.size;
  if(preferredHeight<=0||fabs(current.width-lastSize.width)>1||fabs(current.height-lastSize.height)>1)preferredHeight=current.height;
  NSRect visible=screen.visibleFrame;
  NSRect content=[window contentRectForFrameRect:visible];
  CGFloat h=fmin(preferredHeight,fmin(content.size.height,content.size.width/ratio));
  if(h<=0)return;
  NSRect frame=[window frameRectForContentRect:NSMakeRect(0,0,round(h*ratio),round(h))];
  frame.origin=NSMakePoint(NSMidX(oldFrame)-frame.size.width/2,NSMidY(oldFrame)-frame.size.height/2);
  frame.origin.x=fmax(NSMinX(visible),fmin(frame.origin.x,NSMaxX(visible)-frame.size.width));
  frame.origin.y=fmax(NSMinY(visible),fmin(frame.origin.y,NSMaxY(visible)-frame.size.height));
  [window setFrame:frame display:YES];
  lastSize=window.contentView.bounds.size;
  front_sync_drawable();
 });
}
@interface TOTKWindowDelegate:NSObject<NSWindowDelegate>
@end
@implementation TOTKWindowDelegate
-(void)windowDidBecomeKey:(NSNotification *)n{(void)n;atomic_store(&focused,1);if(window.styleMask&NSWindowStyleMaskFullScreen)[(TOTKInputView *)window.contentView setCursorAutoHideEnabled:YES];runtime_oe_push_message(15);front_mouse_update();fprintf(stderr,"[totk] window gained focus\n");}
-(void)windowDidResignKey:(NSNotification *)n{(void)n;atomic_store(&focused,0);[(TOTKInputView *)window.contentView setCursorAutoHideEnabled:NO];front_mouse_update();runtime_input_clear();runtime_oe_push_message(15);fprintf(stderr,"[totk] window lost focus\n");}
/* The process ends with the window. Save writes go straight to the files (runtime/fs_host.c), so a close in the middle of a
   save waits (up to 15 s, the window already gone) until the game has written and committed it (runtime_fs_save_busy). */
-(void)windowWillClose:(NSNotification *)n{(void)n;
 [(TOTKInputView *)window.contentView setCursorAutoHideEnabled:NO];
 if(mouseHeld){mouseHeld=NO;CGAssociateMouseAndMouseCursorPosition(true);[NSCursor unhide];}
 if(!runtime_fs_save_busy()){fprintf(stderr,"[totk] window closed; graceful guest shutdown pending\n");_exit(0);}
 fprintf(stderr,"[totk] window closed while the game is saving: quitting when the save is done\n");
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
  uint64_t t0=runtime_now_ns();while(runtime_fs_save_busy()&&runtime_now_ns()-t0<15000000000ull)usleep(20000);
  fprintf(stderr,"[totk] save %s after %.2f s; quitting\n",runtime_fs_save_busy()?"still in progress (gave up)":"done",(runtime_now_ns()-t0)/1e9);_exit(0);});
}
-(void)windowDidResize:(NSNotification *)n{(void)n;front_sync_drawable();}
-(void)windowDidEnterFullScreen:(NSNotification *)n{(void)n;[(TOTKInputView *)window.contentView setCursorAutoHideEnabled:window.isKeyWindow];}
-(void)windowDidExitFullScreen:(NSNotification *)n{(void)n;[(TOTKInputView *)window.contentView setCursorAutoHideEnabled:NO];}
/* Whether any part of the window can be seen (TOTK, 2026-10-16 night): macOS stops the display link's callbacks for a
   fully covered window, so presents stop and per-picture measurements of that stretch are void; a test session's log
   says when (the user working in other apps covered the test windows of the frame interpolation tests). */
static _Atomic int windowVisible=-1;   /* -1 not known yet; read by the present path's stall lines (runtime_front_window_visible) */
static void note_occlusion(const char *when){int v=(window.occlusionState&NSWindowOcclusionStateVisible)!=0;atomic_store(&windowVisible,v);
 fprintf(stderr,"[totk] window %s%s (frame %llu)\n",v?"visible":"covered (or on another Space): no presents until it is visible again",when,(unsigned long long)dm_nvn_frame_count());}
-(void)windowDidChangeOcclusionState:(NSNotification *)n{(void)n;note_occlusion("");}
-(void)windowDidChangeBackingProperties:(NSNotification *)n{(void)n;front_sync_drawable();}
@end
static TOTKWindowDelegate *windowDelegate;
int runtime_front_window_visible(void){return atomic_load(&windowVisible);}
void runtime_front_request_close(void){dispatch_async(dispatch_get_main_queue(), ^{[window performClose:nil];});}
/* Use the window-close path, not terminate:, so Command-Q also waits for active saves. */
static void front_install_menu(void){
 NSMenu *menu=[NSMenu new],*appMenu=[NSMenu new];
 NSMenuItem *appItem=[NSMenuItem new];appItem.submenu=appMenu;[menu addItem:appItem];
 NSMenuItem *quit=[[NSMenuItem alloc] initWithTitle:@(TOTK_UI("退出 " GAME_NAME,"Quit " GAME_NAME)) action:@selector(performClose:) keyEquivalent:@"q"];
 quit.keyEquivalentModifierMask=NSEventModifierFlagCommand;quit.target=window;
 [appMenu addItem:quit];front_menubar_fps_add(menu);NSApp.mainMenu=menu;
}
static void *guest_main(void *callback){@autoreleasepool{((void(*)(void))callback)();}return NULL;}
void runtime_front_run(void(*callback)(void)){
 @autoreleasepool{
  bootStartNS=runtime_now_ns();
  [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  runtime_mouse_set_hook(front_mouse_update);
  runtime_gamepad_start();
  /* Default window: the docked output size, 1920x1080, scaled down (16:9 kept) when the screen's visible area is smaller. */
  /* TOTK_WINDOW_SIZE=<w>x<h> (test scripts only, e.g. the 2K output test; the desktop launcher never sets it): another starting size. */
  NSRect vis=NSScreen.mainScreen?NSScreen.mainScreen.visibleFrame:NSMakeRect(0,0,1920,1080+28);CGFloat ww=1920,wh=1080;
  {const char *e=getenv("TOTK_WINDOW_SIZE");int w=0,h=0;if(e&&sscanf(e,"%dx%d",&w,&h)==2&&w>=320&&h>=180&&w<=8192&&h<=8192){ww=w;wh=h;}}
  CGFloat k=fmin(1,fmin(vis.size.width/ww,(vis.size.height-28)/wh));ww=floor(ww*k);wh=floor(wh*k);
  window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,ww,wh) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
  window.releasedWhenClosed=NO;   /* a close that waits for a save (windowWillClose) must not free the window the static pointer still holds */
  /* An agent's test game (TOTK_SLOT_OWNER other than user) says so in its title: it plays a save copy and its script closes it. */
  const char *owner=getenv("TOTK_SLOT_OWNER"),*purpose=getenv("TOTK_SLOT_PURPOSE");
  window.title=owner&&*owner&&strcmp(owner,"user")?[NSString stringWithFormat:@(TOTK_UI("测试局（%s）Ver. %s：%s — 存档副本，进度不会存进你的存档，脚本会自己关闭","Test session (%s) Ver. %s: %s — save copy, progress is not saved to your save, the script closes it")),owner,TOTK_GAME_VERSION,purpose&&*purpose?purpose:TOTK_UI("代理测试","agent test")]:[NSString stringWithFormat:@GAME_NAME "  Mac — Ver. %s",TOTK_GAME_VERSION];
  windowDelegate=[TOTKWindowDelegate new];window.delegate=windowDelegate;
  front_install_menu();
  window.collectionBehavior|=NSWindowCollectionBehaviorFullScreenPrimary;
  window.contentView=[[TOTKInputView alloc] initWithFrame:NSMakeRect(0,0,ww,wh)];
  metalLayer=[CAMetalLayer layer];metalLayer.device=MTLCreateSystemDefaultDevice();metalLayer.pixelFormat=MTLPixelFormatBGRA8Unorm;metalLayer.drawableSize=CGSizeMake(ww,wh);runtime_aspect_view(ww,wh);
  metalLayer.framebufferOnly=NO;window.contentView.wantsLayer=YES;window.contentView.layer=metalLayer;
  bootOverlay=[[NSView alloc] initWithFrame:window.contentView.bounds];bootOverlay.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
  bootOverlay.wantsLayer=YES;bootOverlay.layer.backgroundColor=[NSColor colorWithCalibratedRed:0.035 green:0.075 blue:0.09 alpha:1].CGColor;
  bootStage=[NSTextField labelWithString:@(TOTK_UI("正在启动海拉鲁","Starting Hyrule"))];
  bootStage.font=[NSFont systemFontOfSize:25 weight:NSFontWeightSemibold];bootStage.textColor=NSColor.whiteColor;
  bootStage.alignment=NSTextAlignmentCenter;bootStage.frame=NSMakeRect(0,wh/2+20,ww,40);bootStage.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin|NSViewMaxYMargin;
  bootDetail=[NSTextField labelWithString:@(TOTK_UI("正在准备游戏环境","Preparing the game environment"))];
  bootDetail.font=[NSFont systemFontOfSize:14];bootDetail.textColor=[NSColor colorWithCalibratedWhite:0.72 alpha:1];
  bootDetail.alignment=NSTextAlignmentCenter;bootDetail.frame=NSMakeRect(0,wh/2-20,ww,28);bootDetail.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin|NSViewMaxYMargin;
  bootProgress=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(ww/2-140,wh/2-55,280,10)];
  bootProgress.minValue=0;bootProgress.maxValue=100;bootProgress.indeterminate=YES;bootProgress.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
  [bootOverlay addSubview:bootStage];[bootOverlay addSubview:bootDetail];[bootOverlay addSubview:bootProgress];
  [window.contentView addSubview:bootOverlay];[bootProgress startAnimation:nil];
  front_menubar_fps();
  shortcutHelp=[[TOTKShortcutHelp alloc] initWithFrame:NSZeroRect];shortcutHelp.autoresizingMask=hud_compact()?NSViewMinXMargin|NSViewMinYMargin:NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
  /* Keep discovery/warm-up visible; the help appears after the opaque boot
     overlay is hidden. Key 1 still controls its requested visibility. */
  [window.contentView addSubview:shortcutHelp positioned:NSWindowBelow relativeTo:bootOverlay];
  [(TOTKShortcutHelp *)shortcutHelp position];
  /* The FPS, shader and load lines: in the corner panel above (compact HUD), or with TOTK_HUD=corners drawn into the game picture's corners by the present encoder (gfx/nvn/fps_overlay.c). */
  [window makeFirstResponder:window.contentView];[window center];front_sync_drawable();
  if(assume_focus()){[window orderFrontRegardless];}else{[window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}   /* in front of other apps' windows, keyboard left alone */
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_main_queue(),^{note_occlusion(" 3 s after opening");});
  atomic_store(&focused,1);
  if(CVDisplayLinkCreateWithActiveCGDisplays(&displayLink)||CVDisplayLinkSetOutputCallback(displayLink,vsync_callback,NULL)||CVDisplayLinkStart(displayLink))runtime_fail("native display link initialization");
  pthread_t guest;pthread_attr_t attr;pthread_attr_init(&attr);pthread_attr_setstacksize(&attr,8*1024*1024);int err=pthread_create(&guest,&attr,guest_main,(void *)callback);pthread_attr_destroy(&attr);if(err)runtime_fail("native game thread creation");
  [NSApp run];runtime_fail("native event loop returned unexpectedly");
 }
}
/* Text entry for the game (nn::swkbd::ShowKeyboard, runtime/swkbd_host.c; on the Switch a keyboard applet takes the screen).
   User, 2026-10-17: no on-screen keyboard, just the Mac keyboard. A bar at the bottom of the game window shows the game's
   prompt and one text field (input methods work); Return confirms, Escape cancels. Characters the game disallows and text
   beyond its length limit are removed as they are typed (the caller checks again). The calling guest thread waits on a
   semaphore; the game's keys are cleared while the bar has the keyboard. */
@interface TOTKTextBar:NSView<NSTextFieldDelegate>
@property(strong) NSTextField *field;
@property int maxUnits,minUnits,digitsOnly;
@property uint32_t disabled;
@property(copy) void(^done)(NSString *text);   /* nil: cancelled */
-(void)refilter;
@end
@implementation TOTKTextBar
-(BOOL)allowed:(unichar)c{
 BOOL digit=c>='0'&&c<='9';uint32_t d=self.disabled;
 if(self.digitsOnly&&!digit)return NO;
 if(c<0x20||c==0x7f)return NO;
 if((d&1u<<1&&c==' ')||(d&1u<<2&&c=='@')||(d&1u<<3&&c=='%')||(d&1u<<4&&c=='/')||(d&1u<<5&&c=='\\')||(d&1u<<6&&digit))return NO;
 return YES;
}
-(void)controlTextDidChange:(NSNotification *)n{(void)n;[self refilter];}
-(void)refilter{
 NSText *ed=self.field.currentEditor;if([ed isKindOfClass:NSTextView.class]&&((NSTextView *)ed).hasMarkedText)return;   /* still composing */
 NSString *s=self.field.stringValue;NSMutableString *t=[NSMutableString string];
 [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *sub,NSRange r,NSRange er,BOOL *stop){
  (void)r;(void)er;
  if(sub.length==1&&![self allowed:[sub characterAtIndex:0]])return;
  if(self.maxUnits>0&&t.length+sub.length>(NSUInteger)self.maxUnits){*stop=YES;return;}
  [t appendString:sub];}];
 if(![t isEqualToString:s]){self.field.stringValue=t;NSBeep();}
}
-(void)finish:(NSString *)text{void(^d)(NSString *)=self.done;self.done=nil;if(d)d(text);}
-(BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel{
 (void)c;(void)tv;
 if(sel==@selector(insertNewline:)){[self refilter];NSString *s=self.field.stringValue;
  if((NSInteger)s.length<self.minUnits||!s.length){NSBeep();return YES;}[self finish:s];return YES;}
 if(sel==@selector(cancelOperation:)){[self finish:nil];return YES;}
 return NO;
}
@end
static __weak TOTKTextBar *openBar;   /* main thread only */
void runtime_front_text_test(const char *op,const char *text){
 NSString *o=[NSString stringWithUTF8String:op],*t=[NSString stringWithUTF8String:text?text:""]?:@"";
 dispatch_async(dispatch_get_main_queue(), ^{
  TOTKTextBar *bar=openBar;if(!bar){fprintf(stderr,"[totk] keyboard test: no text entry bar is open\n");return;}
  if([o isEqualToString:@"type"]){bar.field.stringValue=[bar.field.stringValue stringByAppendingString:t];[bar refilter];}
  else if([o isEqualToString:@"enter"])[bar control:bar.field textView:(NSTextView *)bar.field.currentEditor doCommandBySelector:@selector(insertNewline:)];
  else if([o isEqualToString:@"shot"]){   /* the bar as drawn (window screenshots of the game picture do not include AppKit views) */
   NSBitmapImageRep *rep=[bar bitmapImageRepForCachingDisplayInRect:bar.bounds];[bar cacheDisplayInRect:bar.bounds toBitmapImageRep:rep];
   NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];BOOL ok=[png writeToFile:t atomically:YES];
   fprintf(stderr,"[totk] keyboard test: bar picture %s %s\n",t.UTF8String,ok?"written":"FAILED");return;}
  else if([o isEqualToString:@"esc"])[bar control:bar.field textView:(NSTextView *)bar.field.currentEditor doCommandBySelector:@selector(cancelOperation:)];
  fprintf(stderr,"[totk] keyboard test: %s -> field \"%s\"\n",o.UTF8String,bar.field.stringValue.UTF8String);
 });
}
int runtime_front_text_input(const RuntimeTextRequest *req,char *out,size_t out_size){
 if(!window||!req||!out||!out_size){fprintf(stderr,"[totk] keyboard: no game window for text entry; cancelled\n");return 0;}
 NSString *prompt=[NSString stringWithUTF8String:req->prompt?req->prompt:""]?:@"",*initial=[NSString stringWithUTF8String:req->initial?req->initial:""]?:@"";
 int maxU=req->max_units,minU=req->min_units,digits=req->digits_only,secure=req->secure;uint32_t dis=req->disabled;
 __block NSString *result=nil;dispatch_semaphore_t sem=dispatch_semaphore_create(0);
 dispatch_async(dispatch_get_main_queue(), ^{
  NSView *cv=window.contentView;CGFloat w=fmin(720,cv.bounds.size.width-40),h=104;
  TOTKTextBar *bar=[[TOTKTextBar alloc] initWithFrame:NSMakeRect(floor((cv.bounds.size.width-w)/2),48,w,h)];
  bar.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMaxYMargin;bar.wantsLayer=YES;bar.layer.cornerRadius=12;
  bar.layer.backgroundColor=[NSColor colorWithCalibratedRed:0.035 green:0.075 blue:0.09 alpha:0.92].CGColor;
  bar.maxUnits=maxU;bar.minUnits=minU;bar.digitsOnly=digits;bar.disabled=dis;
  NSTextField *label=[NSTextField labelWithString:prompt];label.font=[NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
  label.textColor=NSColor.whiteColor;label.frame=NSMakeRect(18,h-36,w-36,22);label.lineBreakMode=NSLineBreakByTruncatingTail;
  NSString *limit=maxU>0?[NSString stringWithFormat:@(TOTK_UI("最多 %d 个字 · ","Up to %d characters · ")),maxU]:@"";
  NSTextField *hint=[NSTextField labelWithString:[NSString stringWithFormat:@(TOTK_UI("%@用键盘输入，回车确定，Esc 取消","%@Type with the keyboard, Return to confirm, Esc to cancel")),limit]];
  hint.font=[NSFont systemFontOfSize:12];hint.textColor=[NSColor colorWithCalibratedWhite:0.72 alpha:1];hint.alignment=NSTextAlignmentRight;
  hint.frame=NSMakeRect(18,h-36,w-36,20);hint.autoresizingMask=NSViewWidthSizable;
  NSTextField *field=secure?[[NSSecureTextField alloc] initWithFrame:NSMakeRect(18,16,w-36,34)]:[[NSTextField alloc] initWithFrame:NSMakeRect(18,16,w-36,34)];
  field.font=[NSFont systemFontOfSize:20];field.stringValue=initial;field.delegate=bar;field.bezelStyle=NSTextFieldRoundedBezel;bar.field=field;
  __weak TOTKTextBar *weakBar=bar;
  bar.done=^(NSString *text){result=[text copy];[weakBar removeFromSuperview];[window makeFirstResponder:window.contentView];textEntryOpen=0;front_mouse_update();dispatch_semaphore_signal(sem);};
  [bar addSubview:label];[bar addSubview:hint];[bar addSubview:field];[cv addSubview:bar];openBar=bar;
  runtime_input_clear();
  if(window.miniaturized)[window deminiaturize:nil];
  if(!assume_focus()){[NSApp activateIgnoringOtherApps:YES];[window makeKeyAndOrderFront:nil];}   /* test windows never take the keyboard */
  [window makeFirstResponder:field];
  textEntryOpen=1;front_mouse_update();   /* the pointer is the player's while typing */
  fprintf(stderr,"[totk] keyboard: text entry bar shown (%s)\n",prompt.UTF8String);
 });
 dispatch_semaphore_wait(sem,DISPATCH_TIME_FOREVER);
 if(!result)return 0;
 snprintf(out,out_size,"%s",result.UTF8String?result.UTF8String:"");
 return 1;
}
static int viReady;
static unsigned displayIdentity,layerIdentity;
static void vi_initialize(void){if(!metalLayer)runtime_fail("VI requires native macOS window");viReady=1;fprintf(stderr,"[totk] native VI display initialized\n");}
static uint32_t vi_open(void **out){if(!viReady||!out)return 0xf601;*out=&displayIdentity;return 0;}
static uint32_t vi_layer(void **out,void *display){if(!out||display!=&displayIdentity)return 0xf601;*out=&layerIdentity;return 0;}
static uint32_t vi_window(void **out,void *layer){if(!out||layer!=&layerIdentity)return 0xf601;*out=front_metal_layer();return 0;}
static uint32_t vi_vsync(void *ev,void *display){
 if(!ev||display!=&displayIdentity)return 0xf601;hle_bind_system_event(ev,1);
 pthread_mutex_lock(&vsyncLock);if(vsyncCount>=16)runtime_fail("VI display event limit");vsyncEvents[vsyncCount++]=ev;pthread_mutex_unlock(&vsyncLock);return 0;
}
#ifdef GAME_BOTW
static uint32_t vi_scaling_mode(void *layer,int mode){(void)layer;(void)mode;return 0;}
#endif
void *runtime_front_override(const char *name){
 static const struct{const char *name;void *fn;} entries[]={
 {"_ZN2nn2vi10InitializeEv",vi_initialize},{"_ZN2nn2vi18OpenDefaultDisplayEPPNS0_7DisplayE",vi_open},
 {"_ZN2nn2vi11CreateLayerEPPNS0_5LayerEPNS0_7DisplayE",vi_layer},{"_ZN2nn2vi15GetNativeWindowEPPvPNS0_5LayerE",vi_window},
 {"_ZN2nn2vi20GetDisplayVsyncEventEPNS_2os15SystemEventTypeEPNS0_7DisplayE",vi_vsync}
#ifdef GAME_BOTW
 ,{"_ZN2nn2vi19SetLayerScalingModeEPNS0_5LayerENS0_11ScalingModeE",vi_scaling_mode}   /* SDK 7: the window scales itself */
#endif
 };
 for(unsigned i=0;i<sizeof(entries)/sizeof(*entries);i++)if(!strcmp(name,entries[i].name))return entries[i].fn;return NULL;
}
