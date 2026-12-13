/* The production amiibo browser (runtime/frontend.m) without the game: catalog, library scan,
   card layout, detail rewards and the selection write. Needs only AppKit and one dump. */
#include "../games/totk/runtime/frontend.m"
#include <assert.h>

static char chosen[4096];

int setting_read(const char *name, char *word, size_t size, char *path, size_t path_size) {
    (void)name; (void)word; (void)size; (void)path; (void)path_size;
    return 0;
}
void setting_write(const char *name, const char *word, const char *what) {
    (void)name; (void)word; (void)what;
}
void runtime_amiibo_set_path(const char *path) {
    snprintf(chosen, sizeof chosen, "%s", path ? path : "");
}
void runtime_input_clear(void) {}

int main(int argc, const char **argv) { @autoreleasepool {
    assert(argc == 2 || argc == 3);
    [NSApplication sharedApplication];
    setenv("TOTK_AMIIBO_LIBRARY", argv[1], 1);

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 800)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:NO];
    TOTKAmiiboBrowser *browser = [[TOTKAmiiboBrowser alloc] initWithFrame:NSMakeRect(0, 0, 1200, 800)];
    window.contentView = browser;
    [browser layoutSubtreeIfNeeded];
    [browser layout];

    assert(browser.items.count >= 1);
    NSDictionary *item = nil;
    NSInteger index = -1;
    for (NSUInteger i = 0; i < browser.shown.count; i++) {
        if ([browser.shown[i][@"id"] isEqualToString:@"0x0100000000040002"]) {
            item = browser.shown[i];
            index = (NSInteger)i;
            break;
        }
    }
    assert(item);
    assert([item[@"name"] isEqualToString:@"Link"]);
    assert([item[@"valid"] boolValue]);
    assert([item[@"rank"] integerValue] == 2);
    assert(browser.shown.count == browser.items.count);

    /* Spanish is the default even when the rest of the host UI is English. */
    assert([browser.search.placeholderString containsString:@"Buscar"]);
    assert([browser.useButton.title containsString:@"Usar"]);
    assert([browser.gameFilter numberOfItems] == 3);
    assert([[browser.gameFilter itemTitleAtIndex:0] isEqualToString:@"Todos"]);

    browser.selectedIndex = index;
    NSIndexPath *selectedPath = [NSIndexPath indexPathForItem:index inSection:0];
    [browser.collection selectItemsAtIndexPaths:[NSSet setWithObject:selectedPath]
                                 scrollPosition:NSCollectionViewScrollPositionCenteredVertically];
    [browser updateDetail];
    assert([browser selectedItem] == item);
    assert([browser.detailTitle.stringValue isEqualToString:@"Link"]);
    NSString *rewards = browser.rewardText.string;
    assert([rewards containsString:@"Recompensa del cofre"]);
    assert([rewards containsString:@"Tela del Espejo del Crepúsculo"]);

    /* ES / EN control: every visible label and the reward names change language. */
    [browser setLanguage:@"en"];
    assert([[browser.gameFilter itemTitleAtIndex:0] isEqualToString:@"All"]);
    assert([browser.search.placeholderString containsString:@"Search"]);
    assert([browser.useButton.title containsString:@"Use"]);
    rewards = browser.rewardText.string;
    assert([rewards containsString:@"Chest reward"]);
    assert([rewards containsString:@"Mirror of Twilight Fabric"]);
    assert([rewards containsString:@"Epona"]);
    assert([rewards containsString:@"Breath of the Wild"]);
    assert([rewards containsString:@"Tears of the Kingdom"]);

    /* Compatible-game filter: only the figures whose table has an entry (or the
       BotW generic drop) for that game remain. */
    NSUInteger botwCount = 0, totkCount = 0;
    for (NSDictionary *entry in browser.items) {
        if ([entry[@"botw"] boolValue]) botwCount++;
        if ([entry[@"totk"] boolValue]) totkCount++;
    }
    [browser.gameFilter selectItemAtIndex:2];
    [browser gameFilterChanged:browser.gameFilter];
    assert(browser.shown.count == totkCount);
    [browser.gameFilter selectItemAtIndex:1];
    [browser gameFilterChanged:browser.gameFilter];
    assert(browser.shown.count == botwCount);
    [browser.gameFilter selectItemAtIndex:0];
    [browser gameFilterChanged:browser.gameFilter];
    assert(browser.shown.count == browser.items.count);

    /* Back to the default language for the rendered preview. */
    [browser setLanguage:@"es"];
    assert([browser.rewardText.string containsString:@"Recompensa del cofre"]);

    TOTKAmiiboCard *card = [[TOTKAmiiboCard alloc] initWithNibName:nil bundle:nil];
    [card loadView];
    [card configure:item image:totk_amiibo_picture(item[@"id"])];
    assert([card.nameLabel.stringValue isEqualToString:@"Link"]);

    NSBitmapImageRep *rep = [browser bitmapImageRepForCachingDisplayInRect:browser.bounds];
    [browser cacheDisplayInRect:browser.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert(png.length > 5000);
    if (argc == 3) assert([png writeToFile:@(argv[2]) atomically:YES]);

    [browser useSelected];
    assert(strstr(chosen, "/link.bin") != NULL);
    assert(totk_amiibo_browser == nil);
    puts("pass: amiibo browser catalog, card layout, rewards, selection and picture");
    return 0;
}}
