/* patedit's reach into the user's own machine (src/clipboard.pat,
 * src/localopen.pat): the image on the macOS clipboard, read through
 * AppKit's NSPasteboard, and the quarantine mark on the files fetched
 * from a server. Plain C: AppKit and the Objective-C runtime are loaded
 * with dlopen and messaged through objc_msgSend, so the build needs no
 * Objective-C compiler and no framework flag. Elsewhere than macOS every
 * function answers "none". */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef __APPLE__
#include <dlfcn.h>
#include <stdio.h>
#include <sys/xattr.h>
#include <time.h>

typedef void *id;
typedef void *SEL;

static id (*get_class)(const char *);
static SEL (*sel_name)(const char *);
static void *msg_send;

/* the runtime and AppKit, loaded once: 1 when they are there */
static int objc_ready(void) {
    static int state = 0;
    if (state != 0) return state > 0;
    state = -1;
    void *objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_LAZY);
    void *appkit = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY);
    if (!objc || !appkit) return 0;
    get_class = (id (*)(const char *))dlsym(objc, "objc_getClass");
    sel_name = (SEL (*)(const char *))dlsym(objc, "sel_registerName");
    msg_send = dlsym(objc, "objc_msgSend");
    if (!get_class || !sel_name || !msg_send) return 0;
    state = 1;
    return 1;
}

/* objc_msgSend cast to each shape used */
static id send0(id o, const char *s) {
    return ((id (*)(id, SEL))msg_send)(o, sel_name(s));
}
static id send1(id o, const char *s, id a) {
    return ((id (*)(id, SEL, id))msg_send)(o, sel_name(s), a);
}
static id send_str(id o, const char *s, const char *a) {
    return ((id (*)(id, SEL, const char *))msg_send)(o, sel_name(s), a);
}
static id send_rep(id o, const char *s, uint64_t type, id props) {
    return ((id (*)(id, SEL, uint64_t, id))msg_send)(o, sel_name(s), type, props);
}
static uint64_t send_len(id o, const char *s) {
    return ((uint64_t (*)(id, SEL))msg_send)(o, sel_name(s));
}

static uint8_t *image = NULL;
static int64_t image_len = 0;
#endif

/* read the clipboard's image as PNG into a buffer kept here: its length,
 * 0 when the clipboard holds no image (a TIFF, as some applications put,
 * is converted), -1 where there is no system clipboard to read */
int64_t pe_clip_image(void) {
#ifdef __APPLE__
    free(image);
    image = NULL;
    image_len = 0;
    if (!objc_ready()) return -1;
    id pool = send0(send0(get_class("NSAutoreleasePool"), "alloc"), "init");
    id pb = send0(get_class("NSPasteboard"), "generalPasteboard");
    id cls_str = get_class("NSString");
    id data = NULL;
    if (pb) {
        data = send1(pb, "dataForType:", send_str(cls_str, "stringWithUTF8String:", "public.png"));
        if (!data) {
            id tiff = send1(pb, "dataForType:", send_str(cls_str, "stringWithUTF8String:", "public.tiff"));
            if (tiff) {
                id rep = send1(get_class("NSBitmapImageRep"), "imageRepWithData:", tiff);
                /* NSBitmapImageFileTypePNG = 4 */
                if (rep) data = send_rep(rep, "representationUsingType:properties:", 4, send0(get_class("NSDictionary"), "dictionary"));
            }
        }
    }
    if (data) {
        uint64_t n = send_len(data, "length");
        const void *bytes = (const void *)send0(data, "bytes");
        if (n > 0 && bytes) {
            image = malloc(n);
            if (image) {
                memcpy(image, bytes, n);
                image_len = (int64_t)n;
            }
        }
    }
    send0(pool, "drain");
    return image_len;
#else
    return -1;
#endif
}

/* copy the image read by pe_clip_image into buf (n bytes at most) and
 * forget it: the count copied */
int64_t pe_clip_image_take(uint8_t *buf, int64_t n) {
#ifdef __APPLE__
    int64_t k = image_len < n ? image_len : n;
    if (k > 0) memcpy(buf, image, (size_t)k);
    free(image);
    image = NULL;
    image_len = 0;
    return k;
#else
    (void)buf;
    (void)n;
    return 0;
#endif
}

/* mark a file as downloaded (macOS's quarantine: `0081;<hex
 * time>;patedit;`), so the system asks before running anything it is or
 * holds: 0, -1 when it failed, 1 where there is no such mark */
int64_t pe_quarantine(const char *path) {
#ifdef __APPLE__
    char v[64];
    snprintf(v, sizeof v, "0081;%08llx;patedit;", (unsigned long long)time(NULL));
    return setxattr(path, "com.apple.quarantine", v, strlen(v), 0, 0) == 0 ? 0 : -1;
#else
    (void)path;
    return 1;
#endif
}

/* 1 on macOS, else 0 */
int64_t pe_is_mac(void) {
#ifdef __APPLE__
    return 1;
#else
    return 0;
#endif
}
