// MiaoshiWeChatRead — 推断版微信已读
// 微信服务器不下发已读回执；用「对方正在输入 / 对方回复」推断：
// 列表名字右边 ✓ / ✓✓ / 对方正在输入…；聊天 ✓✓ 在自己气泡左边。
// 配置：微信沙盒 Documents/MiaoshiReadConfig.plist
//   fontSize / colorHex / typingColorHex / enabled
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

static NSMutableDictionary *g_state;
static double cfg_font = 11;
static double cfg_r = 0.20, cfg_g = 0.56, cfg_b = 0.93;   // #3390EC
static double typ_r = 0.03, typ_g = 0.76, typ_b = 0.38;   // #07C160
static BOOL cfg_enabled = YES;
static NSString *g_chat;
static NSInteger g_bubbles_seen = -1;

static NSString *doc_path(NSString *file) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:file];
}
static void parse_hex(id hex, double *r, double *g, double *b) {
    if (![hex isKindOfClass:[NSString class]]) return;
    NSString *h = hex;
    if (h.length < 7 || ![h hasPrefix:@"#"]) return;
    unsigned v = 0;
    [[NSScanner scannerWithString:[h substringFromIndex:1]] scanHexInt:&v];
    *r = ((v >> 16) & 255) / 255.0;
    *g = ((v >> 8) & 255) / 255.0;
    *b = (v & 255) / 255.0;
}
static void load_config(void) {
    NSDictionary *cfg = [NSDictionary dictionaryWithContentsOfFile:
                         doc_path(@"MiaoshiReadConfig.plist")];
    if (!cfg) return;
    if (cfg[@"fontSize"]) cfg_font = [cfg[@"fontSize"] doubleValue];
    parse_hex(cfg[@"colorHex"], &cfg_r, &cfg_g, &cfg_b);
    parse_hex(cfg[@"typingColorHex"], &typ_r, &typ_g, &typ_b);
    if (cfg[@"enabled"]) cfg_enabled = [cfg[@"enabled"] boolValue];
}
static void load_state(void) {
    NSData *data = [NSData dataWithContentsOfFile:doc_path(@"MiaoshiReadState.plist")];
    id d = nil;
    if (data) {
        d = [NSPropertyListSerialization propertyListWithData:data
            options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL];
    }
    g_state = [d isKindOfClass:[NSMutableDictionary class]] ? d
              : [NSMutableDictionary dictionary];
}
static void save_state(void) {
    [g_state writeToFile:doc_path(@"MiaoshiReadState.plist") atomically:YES];
}
static double now_ts(void) { return [[NSDate date] timeIntervalSince1970]; }
static NSMutableDictionary *entry_for(NSString *name, BOOL create) {
    if (!name.length) return nil;
    NSMutableDictionary *e = g_state[name];
    if (!e && create) {
        e = [NSMutableDictionary dictionary];
        g_state[name] = e;
    }
    return e;
}
static void set_ts(NSMutableDictionary *e, NSString *k, double ts) {
    if ([e isKindOfClass:[NSMutableDictionary class]]) e[k] = @(ts);
}
static double get_ts(NSDictionary *e, NSString *k) {
    return e ? [e[k] doubleValue] : 0;
}

static void collect_labels(UIView *view, NSMutableArray *out, int depth) {
    if (!view || depth > 14) return;
    if ([view isKindOfClass:[UILabel class]]) [out addObject:view];
    for (UIView *sub in view.subviews) collect_labels(sub, out, depth + 1);
}
static UIViewController *top_vc(void) {
    UIWindow *win = nil;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.isKeyWindow) { win = w; break; }
    }
    if (!win) win = [UIApplication sharedApplication].windows.firstObject;
    UIViewController *vc = win.rootViewController;
    for (int i = 0; i < 12 && vc; i++) {
        if (vc.presentedViewController) { vc = vc.presentedViewController; continue; }
        if ([vc isKindOfClass:[UINavigationController class]]) {
            UIViewController *top = [(UINavigationController *)vc topViewController];
            if (top && top != vc) { vc = top; continue; }
        }
        if ([vc isKindOfClass:[UITabBarController class]]) {
            UIViewController *sel = [(UITabBarController *)vc selectedViewController];
            if (sel && sel != vc) { vc = sel; continue; }
        }
        break;
    }
    return vc;
}
static UIWindow *key_window(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.isKeyWindow) return w;
    }
    return [UIApplication sharedApplication].windows.firstObject;
}
static NSString *find_title(UIWindow *win, BOOL *typing) {
    *typing = NO;
    NSMutableArray *labels = [NSMutableArray array];
    collect_labels(win, labels, 0);
    NSString *title = nil;
    for (UILabel *lab in labels) {
        NSString *txt = lab.text;
        if (![txt isKindOfClass:[NSString class]] || txt.length == 0) continue;
        if ([txt containsString:@"正在输入"]) { *typing = YES; continue; }
        if (title || txt.length >= 30) continue;
        if (!lab.font || lab.font.pointSize < 15) continue;
        double y = 0; UIView *v = lab; int guard = 0;
        while (v && v != win && guard++ < 30) {
            y += v.frame.origin.y;
            v = v.superview;
        }
        if (y > 35 && y < 115) title = txt;
    }
    return title;
}
static UILabel *make_label(UIView *parent, NSInteger tag) {
    UIView *lab = [parent viewWithTag:tag];
    if ([lab isKindOfClass:[UILabel class]]) return (UILabel *)lab;
    UILabel *l = [[UILabel alloc] init];
    l.tag = tag;
    l.userInteractionEnabled = NO;
    [parent addSubview:l];
    return l;
}
static void style_label(UILabel *lab, NSString *text, double r, double g, double b) {
    lab.text = text;
    lab.font = [UIFont systemFontOfSize:cfg_font];
    lab.textColor = [UIColor colorWithRed:r green:g blue:b alpha:1];
    lab.hidden = NO;
}
static BOOL is_own_bubble(UIView *v, double screen_w) {
    CGRect f = v.frame;
    if (f.size.width < 28 || f.size.height < 18 || f.size.width > screen_w * 0.85) return NO;
    if (f.origin.x + f.size.width < screen_w - 90) return NO;
    UIColor *bg = v.backgroundColor;
    if (!bg) return NO;
    double r = 0, g = 0, b = 0, a = 0;
    if (![bg getRed:&r green:&g blue:&b alpha:&a] || a < 0.5) return NO;
    return g > 0.75 && r > 0.35 && r < 0.8 && b < 0.65 && g > r + 0.15;
}
static void scan_bubbles(UIView *view, double screen_w, NSString *chat,
                         int depth, int *found) {
    if (!view || depth > 14) return;
    if ([view isKindOfClass:[UITableViewCell class]] ||
        [view isKindOfClass:[UICollectionViewCell class]]) {
        UIView *content = [(UITableViewCell *)view contentView];
        if (!content) return;
        UIView *bubble = nil;
        for (UIView *s in content.subviews) {
            if (is_own_bubble(s, screen_w)) { bubble = s; break; }
            for (UIView *s2 in s.subviews) {
                if (is_own_bubble(s2, screen_w)) { bubble = s2; break; }
            }
            if (bubble) break;
        }
        if (bubble) {
            (*found)++;
            double bx = 0, by = 0; UIView *v = bubble; int guard = 0;
            while (v && v != content && guard++ < 10) {
                bx += v.frame.origin.x; by += v.frame.origin.y;
                v = v.superview;
            }
            UILabel *lab = make_label(content, 9902);
            NSDictionary *e = entry_for(chat, NO);
            double sent = get_ts(e, @"sent"), read = get_ts(e, @"read");
            BOOL is_read = (read > 0 && read >= sent - 1);
            style_label(lab, is_read ? @"✓✓" : @"✓", cfg_r, cfg_g, cfg_b);
            double w = cfg_font * (is_read ? 1.9 : 1.1);
            double x = bx - w - 3;
            if (x < 2) x = 2;
            lab.frame = CGRectMake(x, by + bubble.frame.size.height - cfg_font - 4,
                                   w + 2, cfg_font + 4);
        } else {
            [content viewWithTag:9902].hidden = YES;
        }
        return;
    }
    for (UIView *sub in view.subviews) scan_bubbles(sub, screen_w, chat, depth + 1, found);
}
static void scan_list(UIView *view, int depth) {
    if (!view || depth > 14) return;
    if ([view isKindOfClass:[UITableViewCell class]]) {
        UIView *content = [(UITableViewCell *)view contentView];
        if (!content) return;
        NSMutableArray *labels = [NSMutableArray array];
        collect_labels(content, labels, 0);
        UILabel *name_lab = nil;
        for (UILabel *lab in labels) {
            if (lab.tag == 9901 || lab.tag == 9902) continue;
            NSString *txt = lab.text;
            if (![txt isKindOfClass:[NSString class]] || txt.length == 0 ||
                txt.length >= 30) continue;
            if (!lab.font || lab.font.pointSize < 15) continue;
            CGRect f = lab.frame;
            if (f.origin.y < 34 && f.origin.x > 40) { name_lab = lab; break; }
        }
        UIView *existing = [content viewWithTag:9901];
        if (!name_lab) { existing.hidden = YES; return; }
        NSString *name = name_lab.text;
        NSDictionary *e = entry_for(name, NO);
        double sent = get_ts(e, @"sent"), read = get_ts(e, @"read"),
               typing = get_ts(e, @"typing");
        if (!e || sent <= 0) { existing.hidden = YES; return; }
        UILabel *lab = make_label(content, 9901);
        NSString *text; double r, g, b;
        if (now_ts() - typing < 6) {
            text = @"对方正在输入…"; r = typ_r; g = typ_g; b = typ_b;
        } else if (read > 0 && read >= sent - 1) {
            text = @"✓✓"; r = cfg_r; g = cfg_g; b = cfg_b;
        } else {
            text = @"✓"; r = 0.6; g = 0.6; b = 0.6;
        }
        style_label(lab, text, r, g, b);
        double name_w = name.length * 16;
        if (name_lab.font) {
            name_w = [name sizeWithAttributes:@{NSFontAttributeName: name_lab.font}].width;
        }
        CGRect nf = name_lab.frame;
        double tw = cfg_font * (text.length > 2 ? 7.5 : (text.length > 1 ? 1.9 : 1.1));
        lab.frame = CGRectMake(nf.origin.x + name_w + 5,
                               nf.origin.y + (nf.size.height - cfg_font - 2) / 2,
                               tw + 4, cfg_font + 4);
        return;
    }
    for (UIView *sub in view.subviews) scan_list(sub, depth + 1);
}

@interface MiaoshiReadTimer : NSObject
@end
@implementation MiaoshiReadTimer
- (void)tick {
    if (!cfg_enabled) return;
    @try {
        UIWindow *win = key_window();
        if (!win) return;
        UIViewController *vc = top_vc();
        NSString *vcname = NSStringFromClass([vc class]);
        BOOL in_chat = [vcname containsString:@"Chat"] &&
                       ![vcname containsString:@"MainFrame"];
        BOOL typing = NO;
        NSString *title = find_title(win, &typing);
        if (in_chat && title) {
            if (![g_chat isEqualToString:title]) {
                g_chat = title;
                g_bubbles_seen = -1;
            }
            if (typing) {
                NSMutableDictionary *e = entry_for(title, YES);
                set_ts(e, @"typing", now_ts());
                set_ts(e, @"read", now_ts());
                save_state();
            }
            int found = 0;
            scan_bubbles(win, win.frame.size.width, title, 0, &found);
            if (g_bubbles_seen >= 0 && found > g_bubbles_seen) {
                if (now_ts() - get_ts(entry_for(title, NO), @"sent") > 3) {
                    set_ts(entry_for(title, YES), @"sent", now_ts());
                    save_state();
                }
            }
            if (found > 0) g_bubbles_seen = found;
        } else {
            g_chat = nil;
            scan_list(win, 0);
        }
    } @catch (NSException *e) {
        NSLog(@"[MiaoshiRead] tick exception: %@", e);
    }
}
@end

%ctor {
    [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationDidFinishLaunchingNotification
        object:nil queue:[NSOperationQueue mainQueue]
        usingBlock:^(NSNotification *note) {
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                load_config();
                load_state();
                MiaoshiReadTimer *target = [[MiaoshiReadTimer alloc] init];
                [NSTimer scheduledTimerWithTimeInterval:0.8 target:target
                    selector:@selector(tick) userInfo:nil repeats:YES];
                // 保活
                static MiaoshiReadTimer *keep;
                keep = target;
            });
        }];
}
