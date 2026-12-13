/* The amiibo menu on iPhone and iPad: the Mac's key-8 browser (runtime/frontend.m) as a touch overlay. The data side --
   catalog, rewards, language, library scan, reward text -- is runtime/amiibo_library.h, shared with the Mac.
   The dumps ship inside the app (build_ipa.py copies the player's library to GameData/amiibo/library; main.m points
   TOTK_AMIIBO_LIBRARY / TOTK_AMIIBO_ASSETS there), so there is no folder to choose: iOS's Files app does not show an
   app's bundle and a picker per scan would be slow.
   Opened from the gear panel ("Amiibo…", touch_pad.m), key 8 on a hardware keyboard, and -- with "Abrir con la runa" on
   (TOTKAmiiboAutoOpen, on by default) -- every time the game starts an amiibo scan: the scan then waits until a card is
   picked (runtime_amiibo_present, applet_host.c) or the game cancels it. While the menu is open the controller is held
   neutral (runtime_input_suspend), so Link does not move behind it. */
#import <UIKit/UIKit.h>
#include "runtime.h"
#include "amiibo_library.h"

void runtime_input_suspend(int);
void runtime_amiibo_present(void);   /* applet_host.c: hand amiibo.txt's dump to a scan that waits for a tag */
static NSString *const kAutoOpen = @"TOTKAmiiboAutoOpen";

static BOOL auto_open(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    return [d objectForKey:kAutoOpen] ? [d boolForKey:kAutoOpen] : YES;
}

static UIColor *rgb(CGFloat r, CGFloat g, CGFloat b) { return [UIColor colorWithRed:r green:g blue:b alpha:1]; }
static UIColor *white(CGFloat w) { return [UIColor colorWithWhite:w alpha:1]; }

static UIImage *amiibo_picture(NSString *amiibo_id) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 400; });
    if (amiibo_id.length < 3) return [UIImage systemImageNamed:@"questionmark.square.dashed"];
    UIImage *image = [cache objectForKey:amiibo_id];
    if (image) return image;
    NSString *path = [NSString stringWithFormat:@"%@/thumbs/%@.png", totk_amiibo_assets(), [amiibo_id substringFromIndex:2]];
    image = [UIImage imageWithContentsOfFile:path] ?: [UIImage systemImageNamed:@"questionmark.square.dashed"];
    if (image) [cache setObject:image forKey:amiibo_id];
    return image;
}

/* ---------- one card ---------- */
@interface TOTKAmiiboCell : UICollectionViewCell
@property(nonatomic, strong) UIImageView *thumb;
@property(nonatomic, strong) UILabel *name, *series, *badge;
@property(nonatomic, assign) BOOL active;
- (void)configure:(NSDictionary *)item;
@end

@implementation TOTKAmiiboCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.contentView.layer.cornerRadius = 12;
        self.contentView.layer.borderWidth = 1;
        self.thumb = [UIImageView new];
        self.thumb.contentMode = UIViewContentModeScaleAspectFit;
        self.thumb.tintColor = white(0.42);
        self.thumb.layer.cornerRadius = 8;
        self.thumb.clipsToBounds = YES;
        self.thumb.backgroundColor = [UIColor colorWithWhite:1 alpha:0.035];
        [self.contentView addSubview:self.thumb];
        self.name = [UILabel new];
        self.name.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        self.name.textAlignment = NSTextAlignmentCenter;
        self.name.numberOfLines = 2;
        [self.contentView addSubview:self.name];
        self.series = [UILabel new];
        self.series.font = [UIFont systemFontOfSize:10];
        self.series.textAlignment = NSTextAlignmentCenter;
        self.series.textColor = white(0.56);
        [self.contentView addSubview:self.series];
        self.badge = [UILabel new];
        self.badge.text = @"✓";
        self.badge.font = [UIFont boldSystemFontOfSize:15];
        self.badge.textColor = rgb(0.42, 0.88, 0.58);
        [self.contentView addSubview:self.badge];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.thumb.frame = CGRectMake(8, 8, w - 16, h - 58);
    self.name.frame = CGRectMake(5, h - 48, w - 10, 30);
    self.series.frame = CGRectMake(5, h - 18, w - 10, 13);
    self.badge.frame = CGRectMake(w - 22, 4, 18, 18);
}
- (void)configure:(NSDictionary *)item {
    self.thumb.image = amiibo_picture(item[@"id"]);
    self.name.text = item[@"name"];
    self.series.text = item[@"series"];
    self.active = [item[@"active"] boolValue];
    self.badge.hidden = !self.active;
    [self applyStyle];
}
- (void)setSelected:(BOOL)selected { [super setSelected:selected]; [self applyStyle]; }
- (void)applyStyle {
    UIColor *green = rgb(0.42, 0.88, 0.58);
    self.contentView.backgroundColor = self.selected ? rgb(0.11, 0.16, 0.23) : rgb(0.075, 0.085, 0.10);
    self.contentView.layer.borderColor = (self.selected ? rgb(0.36, 0.66, 1) : self.active ? green : [UIColor colorWithWhite:1 alpha:0.08]).CGColor;
    self.contentView.layer.borderWidth = self.selected ? 2 : 1;
    self.name.textColor = self.active ? green : white(0.94);
}
@end

/* ---------- the menu ---------- */
@interface TOTKAmiiboMenu : UIView <UICollectionViewDataSource, UICollectionViewDelegate, UITextFieldDelegate>
@property(nonatomic, strong) UIView *panel, *detail;
@property(nonatomic, strong) UILabel *title, *subtitle, *empty, *detailTitle, *detailSeries, *detailID, *autoLabel;
@property(nonatomic, strong) UIButton *closeButton, *useButton;
@property(nonatomic, strong) UITextField *search;
@property(nonatomic, strong) UISegmentedControl *filter, *language;
@property(nonatomic, strong) UISwitch *autoSwitch;
@property(nonatomic, strong) UICollectionView *grid;
@property(nonatomic, strong) UIImageView *detailImage;
@property(nonatomic, strong) UITextView *rewards;
@property(nonatomic, strong) NSArray<NSDictionary *> *items, *shown;
@property(nonatomic, assign) NSInteger selected;
@property(nonatomic, strong) NSString *libraryPath, *gameKey, *baseSubtitle;
@property(nonatomic, assign) BOOL forScan, closed;
@end

static TOTKAmiiboMenu *menu;

@implementation TOTKAmiiboMenu
- (instancetype)initWithFrame:(CGRect)frame forScan:(BOOL)forScan {
    if ((self = [super initWithFrame:frame])) {
        self.forScan = forScan;
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.gameKey = totk_amiibo_game_key();
        self.selected = -1;
        [self build];
        [self scan];
    }
    return self;
}
- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    return l;
}
- (void)build {
    self.panel = [UIView new];
    self.panel.backgroundColor = rgb(0.055, 0.062, 0.075);
    self.panel.layer.cornerRadius = 18;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor;
    [self addSubview:self.panel];

    self.title = [self label:24 weight:UIFontWeightSemibold color:UIColor.whiteColor];
    self.title.text = @"Amiibo";
    [self.panel addSubview:self.title];
    self.subtitle = [self label:12 weight:UIFontWeightRegular color:white(0.58)];
    [self.panel addSubview:self.subtitle];
    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.closeButton setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    self.closeButton.tintColor = white(0.7);
    [self.closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:self.closeButton];

    self.search = [UITextField new];
    self.search.borderStyle = UITextBorderStyleRoundedRect;
    self.search.backgroundColor = rgb(0.12, 0.13, 0.15);
    self.search.textColor = UIColor.whiteColor;
    self.search.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.search.returnKeyType = UIReturnKeyDone;
    self.search.autocorrectionType = UITextAutocorrectionTypeNo;
    self.search.delegate = self;
    [self.search addTarget:self action:@selector(refresh) forControlEvents:UIControlEventEditingChanged];
    [self.panel addSubview:self.search];
    self.filter = [[UISegmentedControl alloc] initWithItems:@[@"", @"BotW", @"TotK"]];
    self.filter.selectedSegmentIndex = 0;
    [self.filter addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    [self.panel addSubview:self.filter];
    self.language = [[UISegmentedControl alloc] initWithItems:@[@"ES", @"EN"]];
    self.language.selectedSegmentIndex = [totk_amiibo_language_code() isEqualToString:@"en"] ? 1 : 0;
    [self.language addTarget:self action:@selector(languageChanged) forControlEvents:UIControlEventValueChanged];
    [self.panel addSubview:self.language];
    self.autoLabel = [self label:12 weight:UIFontWeightMedium color:white(0.75)];
    self.autoLabel.textAlignment = NSTextAlignmentRight;
    [self.panel addSubview:self.autoLabel];
    self.autoSwitch = [UISwitch new];
    self.autoSwitch.on = auto_open();
    [self.autoSwitch addTarget:self action:@selector(autoChanged) forControlEvents:UIControlEventValueChanged];
    [self.panel addSubview:self.autoSwitch];

    UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
    flow.itemSize = CGSizeMake(124, 176);
    flow.minimumInteritemSpacing = 10;
    flow.minimumLineSpacing = 12;
    flow.sectionInset = UIEdgeInsetsMake(10, 10, 10, 10);
    self.grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:flow];
    self.grid.backgroundColor = rgb(0.035, 0.04, 0.05);
    self.grid.layer.cornerRadius = 12;
    self.grid.dataSource = self;
    self.grid.delegate = self;
    self.grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.grid registerClass:TOTKAmiiboCell.class forCellWithReuseIdentifier:@"amiibo"];
    UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTap:)];
    twice.numberOfTapsRequired = 2;
    twice.delaysTouchesBegan = NO;
    [self.grid addGestureRecognizer:twice];
    [self.panel addSubview:self.grid];
    self.empty = [self label:15 weight:UIFontWeightRegular color:white(0.6)];
    self.empty.numberOfLines = 0;
    self.empty.textAlignment = NSTextAlignmentCenter;
    [self.panel addSubview:self.empty];

    self.detail = [UIView new];
    self.detail.backgroundColor = rgb(0.065, 0.073, 0.088);
    self.detail.layer.cornerRadius = 12;
    [self.panel addSubview:self.detail];
    self.detailImage = [UIImageView new];
    self.detailImage.contentMode = UIViewContentModeScaleAspectFit;
    self.detailImage.tintColor = white(0.45);
    [self.detail addSubview:self.detailImage];
    self.detailTitle = [self label:20 weight:UIFontWeightSemibold color:UIColor.whiteColor];
    self.detailTitle.adjustsFontSizeToFitWidth = YES;
    self.detailTitle.minimumScaleFactor = 0.7;
    [self.detail addSubview:self.detailTitle];
    self.detailSeries = [self label:12 weight:UIFontWeightRegular color:white(0.62)];
    [self.detail addSubview:self.detailSeries];
    self.detailID = [UILabel new];
    self.detailID.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    self.detailID.textColor = white(0.48);
    self.detailID.adjustsFontSizeToFitWidth = YES;
    self.detailID.minimumScaleFactor = 0.7;
    [self.detail addSubview:self.detailID];
    self.rewards = [UITextView new];
    self.rewards.editable = NO;
    self.rewards.backgroundColor = UIColor.clearColor;
    self.rewards.textContainerInset = UIEdgeInsetsMake(2, 0, 2, 0);
    [self.detail addSubview:self.rewards];
    self.useButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.useButton.backgroundColor = rgb(0.28, 0.55, 0.95);
    self.useButton.layer.cornerRadius = 10;
    self.useButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [self.useButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [self.useButton setTitleColor:white(0.6) forState:UIControlStateDisabled];
    [self.useButton addTarget:self action:@selector(useSelected) forControlEvents:UIControlEventTouchUpInside];
    [self.detail addSubview:self.useButton];
    [self applyLanguage];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    UIEdgeInsets safe = self.safeAreaInsets;
    CGRect area = UIEdgeInsetsInsetRect(self.bounds, safe);
    CGFloat pw = MIN(1320, area.size.width - 24), ph = MIN(860, area.size.height - 24);
    self.panel.frame = CGRectMake(floor(CGRectGetMidX(area) - pw / 2), floor(CGRectGetMidY(area) - ph / 2), pw, ph);
    /* header: title + close on the first line, the controls on the second */
    self.title.frame = CGRectMake(20, 14, 160, 30);
    self.closeButton.frame = CGRectMake(pw - 50, 10, 40, 40);
    self.subtitle.frame = CGRectMake(130, 22, pw - 130 - 60, 18);
    CGFloat y = 54, x = 20;
    CGFloat searchW = MIN(280, pw * 0.26);
    self.search.frame = CGRectMake(x, y, searchW, 34); x += searchW + 10;
    self.filter.frame = CGRectMake(x, y + 1, 190, 32); x += 200;
    self.language.frame = CGRectMake(x, y + 1, 90, 32); x += 100;
    self.autoSwitch.frame = CGRectMake(pw - 20 - 51, y + 2, 51, 31);
    self.autoLabel.frame = CGRectMake(x, y + 2, CGRectGetMinX(self.autoSwitch.frame) - 8 - x, 31);
    CGFloat top = y + 46, bottom = 16, h = ph - top - bottom;
    CGFloat detailW = MIN(380, pw * 0.36);
    self.grid.frame = CGRectMake(16, top, pw - 16 - 12 - detailW - 16, h);
    self.empty.frame = CGRectInset(self.grid.frame, 24, 24);
    self.detail.frame = CGRectMake(pw - 16 - detailW, top, detailW, h);
    CGFloat imageH = MIN(190, MAX(110, h * 0.27)), imageW = imageH * 150.0 / 181.0;
    self.detailImage.frame = CGRectMake(floor((detailW - imageW) / 2), 14, imageW, imageH);
    CGFloat dy = 14 + imageH + 8, inner = detailW - 32;
    self.detailTitle.frame = CGRectMake(16, dy, inner, 26); dy += 28;
    self.detailSeries.frame = CGRectMake(16, dy, inner, 17); dy += 19;
    self.detailID.frame = CGRectMake(16, dy, inner, 15); dy += 22;
    self.useButton.frame = CGRectMake(16, h - 16 - 48, inner, 48);
    self.rewards.frame = CGRectMake(12, dy, detailW - 24, MAX(60, CGRectGetMinY(self.useButton.frame) - 10 - dy));
}
- (void)scan {
    self.libraryPath = totk_amiibo_library();
    self.items = totk_amiibo_scan(self.libraryPath);
    [self updateBaseSubtitle];
    [self refresh];
}
- (void)updateBaseSubtitle {
    NSInteger special = 0;
    for (NSDictionary *item in self.items) if ([item[@"rank"] integerValue] >= 2) special++;
    NSString *counts = totk_amiibo_ui([NSString stringWithFormat:@"%lu figuras  ·  %ld con recompensas únicas", (unsigned long)self.items.count, (long)special],
                                      [NSString stringWithFormat:@"%lu figures  ·  %ld with unique rewards", (unsigned long)self.items.count, (long)special]);
    self.baseSubtitle = [NSString stringWithFormat:@"%s %s  ·  %@", GAME_NAME, TOTK_GAME_VERSION, counts];
}
- (void)applyLanguage {
    self.search.attributedPlaceholder = [[NSAttributedString alloc] initWithString:totk_amiibo_ui(@"Buscar nombre o serie", @"Search name or series")
                                                                        attributes:@{NSForegroundColorAttributeName: white(0.45)}];
    [self.filter setTitle:totk_amiibo_ui(@"Todos", @"All") forSegmentAtIndex:0];
    self.autoLabel.text = totk_amiibo_ui(@"Abrir con la runa", @"Open with the rune");
    [self updateBaseSubtitle];
    [self refresh];
}
- (void)languageChanged {
    totk_amiibo_set_language(self.language.selectedSegmentIndex == 1 ? @"en" : @"es");
    [self applyLanguage];
}
- (void)autoChanged {
    [NSUserDefaults.standardUserDefaults setBool:self.autoSwitch.on forKey:kAutoOpen];
    fprintf(stderr, "[totk] amiibo menu: open with the rune %s\n", self.autoSwitch.on ? "on" : "off");
}
- (NSDictionary *)selectedItem {
    return self.selected >= 0 && self.selected < (NSInteger)self.shown.count ? self.shown[(NSUInteger)self.selected] : nil;
}
- (void)refresh {
    NSString *keep = [self selectedItem][@"path"];
    NSString *query = totk_amiibo_trim(self.search.text ?: @"").lowercaseString;
    NSInteger filter = self.filter.selectedSegmentIndex;
    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    NSInteger activeIndex = -1;
    for (NSDictionary *item in self.items) {
        if (filter == 1 && ![item[@"botw"] boolValue]) continue;
        if (filter == 2 && ![item[@"totk"] boolValue]) continue;
        if (query.length) {
            NSString *hay = [NSString stringWithFormat:@"%@ %@ %@ %@", item[@"name"], item[@"series"], item[@"relative"], item[@"id"]].lowercaseString;
            if ([hay rangeOfString:query].location == NSNotFound) continue;
        }
        if ([item[@"active"] boolValue]) activeIndex = (NSInteger)shown.count;
        [shown addObject:item];
    }
    self.shown = shown;
    [self.grid reloadData];
    NSInteger index = -1;
    if (keep.length) for (NSUInteger i = 0; i < shown.count; i++) if ([shown[i][@"path"] isEqualToString:keep]) { index = (NSInteger)i; break; }
    if (index < 0) index = activeIndex >= 0 ? activeIndex : shown.count ? 0 : -1;   /* first open: the card picked last time */
    self.selected = index;
    if (index >= 0) {
        [self.grid layoutIfNeeded];
        [self.grid selectItemAtIndexPath:[NSIndexPath indexPathForItem:index inSection:0] animated:NO
                          scrollPosition:UICollectionViewScrollPositionCenteredVertically];
    }
    [self updateDetail];
    self.empty.hidden = shown.count > 0;
    if (!shown.count) {
        if (!self.items.count)
            self.empty.text = [NSString stringWithFormat:totk_amiibo_ui(@"Esta app no trae amiibo.\n\nSe incluyen al compilar desde:\n%@",
                                                                       @"This app has no amiibo.\n\nThey are bundled at build time from:\n%@"),
                               @"games/totk/assets/amiibo/library"];
        else if (query.length)
            self.empty.text = [NSString stringWithFormat:totk_amiibo_ui(@"Ningún amiibo coincide con “%@”", @"No amiibo matches “%@”"), self.search.text];
        else
            self.empty.text = [NSString stringWithFormat:totk_amiibo_ui(@"No hay figuras compatibles con %@.", @"No figure is compatible with %@."), filter == 1 ? @"BotW" : @"TotK"];
    }
    if (self.forScan) self.subtitle.text = totk_amiibo_ui(@"La runa está esperando: elige una figura", @"The rune is waiting: pick a figure");
    else if (query.length || filter > 0)
        self.subtitle.text = [NSString stringWithFormat:totk_amiibo_ui(@"%lu de %lu figuras", @"%lu of %lu figures"), (unsigned long)shown.count, (unsigned long)self.items.count];
    else self.subtitle.text = self.baseSubtitle;
}
- (void)updateDetail {
    NSDictionary *item = [self selectedItem];
    self.detail.hidden = !item;
    if (!item) return;
    self.detailImage.image = amiibo_picture(item[@"id"]);
    self.detailTitle.text = item[@"name"];
    self.detailSeries.text = item[@"series"];
    NSString *valid = [item[@"valid"] boolValue] ? totk_amiibo_ui(@"NTAG215 válido", @"valid NTAG215") : totk_amiibo_ui(@"dump inválido", @"invalid dump");
    NSString *compatible = [item[@"compatible"] boolValue] ? totk_amiibo_ui(@"en este juego", @"in this game") : totk_amiibo_ui(@"no está en este juego", @"not in this game");
    self.detailID.text = [NSString stringWithFormat:@"%@  ·  %@  ·  %@", item[@"id"], valid, compatible];
    self.useButton.enabled = [item[@"valid"] boolValue];
    self.useButton.alpha = self.useButton.enabled ? 1 : 0.45;
    NSString *title = self.forScan ? totk_amiibo_ui(@"Escanear este amiibo", @"Scan this amiibo")
                    : [item[@"active"] boolValue] ? totk_amiibo_ui(@"Elegido para el próximo escaneo", @"Selected for next scan")
                    : totk_amiibo_ui(@"Usar este amiibo", @"Use this amiibo");
    [self.useButton setTitle:title forState:UIControlStateNormal];
    NSDictionary<NSString *, UIFont *> *fonts = @{@"body": [UIFont systemFontOfSize:14], @"small": [UIFont systemFontOfSize:12],
        @"heading": [UIFont boldSystemFontOfSize:15], @"label": [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]};
    NSDictionary<NSString *, UIColor *> *colors = @{@"white": white(0.9), @"gray": white(0.62), @"faint": white(0.44),
        @"botw": rgb(0.46, 0.86, 0.62), @"totk": rgb(0.98, 0.8, 0.36), @"warn": rgb(1, 0.6, 0.36)};
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    for (NSArray *segment in totk_amiibo_reward_segments(item, self.gameKey)) {
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.paragraphSpacingBefore = [segment[3] doubleValue];
        style.lineSpacing = 2;
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:segment[0] attributes:@{
            NSFontAttributeName: fonts[segment[1]], NSForegroundColorAttributeName: colors[segment[2]], NSParagraphStyleAttributeName: style}]];
    }
    self.rewards.attributedText = text;
    [self.rewards setContentOffset:CGPointZero animated:NO];
}
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section { (void)view; (void)section; return (NSInteger)self.shown.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
    TOTKAmiiboCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"amiibo" forIndexPath:path];
    [cell configure:self.shown[(NSUInteger)path.item]];
    return cell;
}
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)path {
    (void)view;
    [self.search resignFirstResponder];
    self.selected = path.item;
    [self updateDetail];
}
- (void)doubleTap:(UITapGestureRecognizer *)gesture {
    NSIndexPath *path = [self.grid indexPathForItemAtPoint:[gesture locationInView:self.grid]];
    if (!path) return;
    self.selected = path.item;
    [self useSelected];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return NO; }
- (void)useSelected {
    NSDictionary *item = [self selectedItem];
    if (!item || ![item[@"valid"] boolValue]) return;
    runtime_amiibo_set_path([item[@"path"] fileSystemRepresentation]);
    fprintf(stderr, "[totk] amiibo menu: selected %s\n", [item[@"relative"] UTF8String]);
    [self close];
    runtime_amiibo_present();   /* a scan that is waiting gets it now; otherwise the next scan reads amiibo.txt */
}
- (void)close {
    if (self.closed) return;
    self.closed = YES;
    [self endEditing:YES];
    [UIView animateWithDuration:0.12 animations:^{ self.alpha = 0; } completion:^(BOOL done) { (void)done; [self removeFromSuperview]; }];
    if (menu == self) menu = nil;
    runtime_input_suspend(0);
    runtime_input_clear();
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {   /* a tap on the dim area outside the panel */
    (void)event;
    if (!CGRectContainsPoint(self.panel.frame, [touches.anyObject locationInView:self])) [self close];
}
@end

static UIWindow *key_window(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) return w;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class]) return ((UIWindowScene *)scene).windows.firstObject;
    return nil;
}

/* Open the menu (main queue); for_scan: the game's scan is waiting for it. Already open: it stays, now for the scan. */
void amiibo_ios_present(int for_scan) {
    if (menu) { if (for_scan && !menu.forScan) { menu.forScan = YES; [menu refresh]; } return; }
    UIWindow *window = key_window();
    if (!window) return;
    TOTKAmiiboMenu *m = [[TOTKAmiiboMenu alloc] initWithFrame:window.bounds forScan:for_scan != 0];
    menu = m;
    runtime_input_suspend(1);   /* the controller does not move Link behind the menu */
    m.alpha = 0;
    [window addSubview:m];
    [UIView animateWithDuration:0.12 animations:^{ m.alpha = 1; }];
    fprintf(stderr, "[totk] amiibo menu: %lu dumps in %s%s\n", (unsigned long)m.items.count, m.libraryPath.UTF8String, for_scan ? " (scan waiting)" : "");
}

/* Key 8 on a hardware keyboard (input.c): open or close, as on the Mac. */
void runtime_amiibo_pick(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ if (menu) [menu close]; else amiibo_ios_present(0); });
}

/* applet_host.c, on the game's thread when a scan starts: 1 = the menu opens and the scan waits for its pick. Off, or no
   dumps in the app: 0, and the scan presents amiibo.txt's dump at once (the Mac's behaviour). */
int runtime_amiibo_detection_started(void) {
    if (!auto_open()) return 0;
    BOOL directory = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:totk_amiibo_library() isDirectory:&directory] || !directory) return 0;
    dispatch_async(dispatch_get_main_queue(), ^{ amiibo_ios_present(1); });
    return 1;
}
