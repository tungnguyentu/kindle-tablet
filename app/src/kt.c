/* The native part of the standalone Kindle Tablet: a gray canvas, text, pictures, the e-ink
 * screen, touch, plain HTTP over TCP, and files. Everything else is Lua (../lua).
 * With KT_SIM=1 there is no Kindle: the canvas stays in memory and commands come from stdin. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/input.h>
#include <math.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <lauxlib.h>
#include <lua.h>
#include <lualib.h>

#define STB_TRUETYPE_IMPLEMENTATION
#include "../thirdparty/stb_truetype.h"
#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_HDR
#define STBI_NO_LINEAR
#include "../thirdparty/stb_image.h"
#define NANOSVG_IMPLEMENTATION
#include "../thirdparty/nanosvg.h"
#define NANOSVGRAST_IMPLEMENTATION
#include "../thirdparty/nanosvgrast.h"

/* The kernel interface of the e-ink controller in the Kindle Basic 3 (Rex board). */
struct mxcfb_rect { uint32_t top, left, width, height; };
struct mxcfb_alt { uint32_t phys, width, height; struct mxcfb_rect region; };
struct mxcfb_update_rex {
    struct mxcfb_rect region;
    uint32_t waveform, mode, marker;
    int temp;
    unsigned flags;
    int dither, quant;
    struct mxcfb_alt alt;
    uint32_t hist_bw, hist_gray;
};
#define SEND_UPDATE_REX _IOW('F', 0x2E, struct mxcfb_update_rex)
enum { WAVE_DU = 1, WAVE_GC16 = 2, WAVE_GL16 = 3, WAVE_AUTO = 257, TEMP_AMBIENT = 0x1000 };

static int sim;
static int nat_w = 600, nat_h = 800; /* the panel, upright */
static int W = 600, H = 800, rot;    /* the canvas, after rotation (0..3, clockwise) */
static uint8_t *canvas;

static int fb_fd = -1, fb_bytes, fb_stride;
static uint8_t *fb_mem;
static size_t fb_len;
static int touch_fd = -1, touch_max_x, touch_max_y;
static int child_fd = -1;
static pid_t child_pid;
static char line_buf[4096];
static int line_len;

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

/* Screen ------------------------------------------------------------------ */

static int open_fb(void) {
    struct fb_var_screeninfo v;
    struct fb_fix_screeninfo f;
    if ((fb_fd = open("/dev/fb0", O_RDWR | O_CLOEXEC)) < 0) return -1;
    if (ioctl(fb_fd, FBIOGET_VSCREENINFO, &v) || ioctl(fb_fd, FBIOGET_FSCREENINFO, &f)) return -1;
    fb_bytes = v.bits_per_pixel / 8;
    fb_stride = f.line_length;
    fb_len = f.smem_len;
    nat_w = v.xres;
    nat_h = v.yres;
    fprintf(stderr, "screen: %s %ux%u, %u bpp, stride %d, gray %u, rotate %u\n", f.id, v.xres, v.yres,
            v.bits_per_pixel, fb_stride, v.grayscale, v.rotate);
    if ((fb_bytes != 1 && fb_bytes != 4) || (size_t)fb_stride * nat_h > fb_len) return -1;
    fb_mem = mmap(NULL, fb_len, PROT_READ | PROT_WRITE, MAP_SHARED, fb_fd, 0);
    return fb_mem == MAP_FAILED ? -1 : 0;
}

static void to_native(int x, int y, int *nx, int *ny) {
    switch (rot) {
    case 1: *nx = nat_w - 1 - y; *ny = x; break;
    case 2: *nx = nat_w - 1 - x; *ny = nat_h - 1 - y; break;
    case 3: *nx = y; *ny = nat_h - 1 - x; break;
    default: *nx = x; *ny = y;
    }
}

static void to_canvas(int nx, int ny, int *x, int *y) {
    switch (rot) {
    case 1: *x = ny; *y = nat_w - 1 - nx; break;
    case 2: *x = nat_w - 1 - nx; *y = nat_h - 1 - ny; break;
    case 3: *x = nat_h - 1 - ny; *y = nx; break;
    default: *x = nx; *y = ny;
    }
}

static int clip(int *x, int *y, int *w, int *h) {
    if (*x < 0) { *w += *x; *x = 0; }
    if (*y < 0) { *h += *y; *y = 0; }
    if (*x + *w > W) *w = W - *x;
    if (*y + *h > H) *h = H - *y;
    return *w > 0 && *h > 0;
}

/* refresh(x, y, w, h, flash): copies a part of the canvas to the panel. */
static int l_refresh(lua_State *L) {
    int x = luaL_checkint(L, 1), y = luaL_checkint(L, 2), w = luaL_checkint(L, 3), h = luaL_checkint(L, 4);
    int flash = lua_toboolean(L, 5);
    static uint32_t marker = 1;
    if (!clip(&x, &y, &w, &h)) return 0;
    if (sim) {
        printf("refresh %d %d %d %d%s\n", x, y, w, h, flash ? " flash" : "");
        fflush(stdout);
        return 0;
    }
    for (int j = y; j < y + h; j++)
        for (int i = x; i < x + w; i++) {
            int nx, ny;
            to_native(i, j, &nx, &ny);
            uint8_t v = canvas[j * W + i], *p = fb_mem + ny * fb_stride + nx * fb_bytes;
            p[0] = v;
            if (fb_bytes == 4) { p[1] = p[2] = v; p[3] = 0xFF; }
        }
    int ax, ay, bx, by;
    to_native(x, y, &ax, &ay);
    to_native(x + w - 1, y + h - 1, &bx, &by);
    if (ax > bx) { int t = ax; ax = bx; bx = t; }
    if (ay > by) { int t = ay; ay = by; by = t; }
    /* The driver does not accept regions of one pixel. */
    if (bx == ax) { if (bx + 1 < nat_w) bx++; else ax--; }
    if (by == ay) { if (by + 1 < nat_h) by++; else ay--; }
    struct mxcfb_update_rex u;
    memset(&u, 0, sizeof u);
    u.region.left = ax;
    u.region.top = ay;
    u.region.width = bx - ax + 1;
    u.region.height = by - ay + 1;
    u.waveform = flash ? WAVE_GC16 : WAVE_AUTO;
    u.mode = flash ? 1 : 0;
    u.marker = marker++;
    u.temp = TEMP_AMBIENT;
    u.hist_bw = WAVE_DU;
    u.hist_gray = WAVE_GC16;
    if (ioctl(fb_fd, SEND_UPDATE_REX, &u) < 0) fprintf(stderr, "screen update: %s\n", strerror(errno));
    return 0;
}

static int l_rotate(lua_State *L) {
    rot = luaL_checkint(L, 1) & 3;
    W = rot & 1 ? nat_h : nat_w;
    H = rot & 1 ? nat_w : nat_h;
    memset(canvas, 0xFF, (size_t)W * H);
    lua_pushinteger(L, W);
    lua_pushinteger(L, H);
    return 2;
}

static int l_size(lua_State *L) {
    lua_pushinteger(L, W);
    lua_pushinteger(L, H);
    return 2;
}

static int l_shot(lua_State *L) {
    FILE *f = fopen(luaL_checkstring(L, 1), "wb");
    if (!f) return 0;
    fprintf(f, "P5\n%d %d\n255\n", W, H);
    fwrite(canvas, 1, (size_t)W * H, f);
    fclose(f);
    lua_pushboolean(L, 1);
    return 1;
}

/* Drawing ------------------------------------------------------------------ */

static void mix(int x, int y, int colour, int alpha) {
    if (x < 0 || y < 0 || x >= W || y >= H || alpha <= 0) return;
    uint8_t *p = canvas + y * W + x;
    *p = (*p * (255 - alpha) + colour * alpha + 127) / 255;
}

static int l_rect(lua_State *L) {
    int x = luaL_checkint(L, 1), y = luaL_checkint(L, 2), w = luaL_checkint(L, 3), h = luaL_checkint(L, 4);
    int c = luaL_checkint(L, 5);
    if (clip(&x, &y, &w, &h))
        for (int j = y; j < y + h; j++) memset(canvas + j * W + x, c, w);
    return 0;
}

/* Distance from a point to the edge of a rounded box; negative inside. */
static float rr_dist(float px, float py, float w, float h, float r) {
    float qx = fabsf(px - w / 2) - w / 2 + r, qy = fabsf(py - h / 2) - h / 2 + r;
    float ox = qx > 0 ? qx : 0, oy = qy > 0 ? qy : 0;
    float in = qx > qy ? qx : qy;
    return sqrtf(ox * ox + oy * oy) + (in < 0 ? in : 0) - r;
}

static int cover(float d) {
    float a = 0.5f - d;
    return a <= 0 ? 0 : a >= 1 ? 255 : (int)(a * 255 + 0.5f);
}

/* round(x, y, w, h, radius, colour, border): a filled box, or a frame when border > 0. */
static int l_round(lua_State *L) {
    int x = luaL_checkint(L, 1), y = luaL_checkint(L, 2), w = luaL_checkint(L, 3), h = luaL_checkint(L, 4);
    float r = luaL_checknumber(L, 5);
    int c = luaL_checkint(L, 6), b = luaL_optint(L, 7, 0);
    if (r > w / 2.f) r = w / 2.f;
    if (r > h / 2.f) r = h / 2.f;
    for (int j = 0; j < h; j++)
        for (int i = 0; i < w; i++) {
            if (b > 0 && j > r + b && j < h - r - b && i == b) i = w - b; /* skip the empty middle */
            float d = rr_dist(i + .5f, j + .5f, w, h, r);
            int a = cover(d);
            if (b > 0) a -= cover(d + b);
            mix(x + i, y + j, c, a);
        }
    return 0;
}

/* invert(x, y, w, h): the answer to a tap on a key. */
static int l_invert(lua_State *L) {
    int x = luaL_checkint(L, 1), y = luaL_checkint(L, 2), w = luaL_checkint(L, 3), h = luaL_checkint(L, 4);
    if (clip(&x, &y, &w, &h))
        for (int j = y; j < y + h; j++)
            for (int i = x; i < x + w; i++) canvas[j * W + i] ^= 0xFF;
    return 0;
}

/* Text --------------------------------------------------------------------- */

#define MAX_FONTS 12
#define SLOTS 4096
struct glyph { uint64_t key; uint8_t *bits; int w, h, ox, oy; float adv; };
static struct { stbtt_fontinfo info; unsigned char *data; char *path; } fonts[MAX_FONTS];
static int n_fonts;
static struct glyph glyphs[SLOTS];

/* Fonts stay in the file cache instead of private memory: the Chinese one alone has 16 MB. */
static uint8_t *map_file(const char *path, size_t *len) {
    struct stat st;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NULL;
    void *d = fstat(fd, &st) || st.st_size < 12 ? MAP_FAILED : mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    *len = st.st_size;
    return d == MAP_FAILED ? NULL : d;
}

static int l_font(lua_State *L) {
    const char *path = luaL_checkstring(L, 1);
    for (int i = 0; i < n_fonts; i++)
        if (!strcmp(fonts[i].path, path)) { lua_pushinteger(L, i); return 1; }
    size_t len = 0;
    unsigned char *d = n_fonts < MAX_FONTS ? map_file(path, &len) : NULL;
    if (!d) return 0;
    if (!stbtt_InitFont(&fonts[n_fonts].info, d, stbtt_GetFontOffsetForIndex(d, 0))) { munmap(d, len); return 0; }
    fonts[n_fonts].data = d;
    fonts[n_fonts].path = strdup(path);
    lua_pushinteger(L, n_fonts++);
    return 1;
}

static int next_cp(const uint8_t **s, const uint8_t *end) {
    int c = *(*s)++, n = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
    if (!n) return c < 0x80 ? c : 0xFFFD;
    c &= 0x3F >> n;
    while (n-- && *s < end && (**s & 0xC0) == 0x80) c = c << 6 | (*(*s)++ & 0x3F);
    return c;
}

/* sub is a quarter-pixel shift, so letters keep even gaps. A letter that the font
 * does not have comes from the first other font that has it. */
static struct glyph *get_glyph(int font, int size, int cp, int sub) {
    uint64_t key = (uint64_t)cp << 32 | (uint64_t)size << 16 | (uint64_t)font << 4 | sub << 1 | 1;
    struct glyph *g = &glyphs[(key * 0x9E3779B97F4A7C15ull) >> 52];
    if (g->key == key) return g;
    if (g->bits) free(g->bits);
    memset(g, 0, sizeof *g);
    g->key = key;
    int src = font, idx = stbtt_FindGlyphIndex(&fonts[font].info, cp);
    for (int i = 0; !idx && i < n_fonts; i++)
        if ((idx = stbtt_FindGlyphIndex(&fonts[i].info, cp))) src = i;
    /* No font here has emoji or their joiners. An empty box for each would only disturb the text. */
    if (!idx && (cp >= 0x1F000 || (cp >= 0x2600 && cp <= 0x27BF) || (cp >= 0xFE00 && cp <= 0xFE0F) || cp == 0x200D || cp == 0x20E3)) return g;
    stbtt_fontinfo *f = &fonts[src].info;
    float scale = stbtt_ScaleForMappingEmToPixels(f, size);
    int adv, lsb;
    stbtt_GetGlyphHMetrics(f, idx, &adv, &lsb);
    g->adv = adv * scale;
    g->bits = stbtt_GetGlyphBitmapSubpixel(f, scale, scale, sub / 4.f, 0, idx, &g->w, &g->h, &g->ox, &g->oy);
    return g;
}

static int check_font(lua_State *L, int arg) {
    int f = luaL_checkint(L, arg);
    luaL_argcheck(L, f >= 0 && f < n_fonts, arg, "unknown font");
    return f;
}

static int l_text_width(lua_State *L) {
    int font = check_font(L, 1), size = luaL_checkint(L, 2);
    size_t n;
    const uint8_t *s = (const uint8_t *)luaL_checklstring(L, 3, &n), *end = s + n;
    float x = 0;
    while (s < end) x += get_glyph(font, size, next_cp(&s, end), 0)->adv;
    lua_pushinteger(L, (int)ceilf(x));
    return 1;
}

static int l_text(lua_State *L) {
    int font = check_font(L, 1), size = luaL_checkint(L, 2);
    size_t n;
    const uint8_t *s = (const uint8_t *)luaL_checklstring(L, 3, &n), *end = s + n;
    float x = luaL_checknumber(L, 4);
    int base = luaL_checkint(L, 5), colour = luaL_checkint(L, 6);
    while (s < end) {
        int px = (int)floorf(x), sub = (int)((x - px) * 4);
        struct glyph *g = get_glyph(font, size, next_cp(&s, end), sub);
        for (int j = 0; j < g->h; j++)
            for (int i = 0; i < g->w; i++) mix(px + g->ox + i, base + g->oy + j, colour, g->bits[j * g->w + i]);
        x += g->adv;
    }
    return 0;
}

static int l_ascent(lua_State *L) {
    int font = check_font(L, 1), size = luaL_checkint(L, 2), a, d, gap;
    stbtt_GetFontVMetrics(&fonts[font].info, &a, &d, &gap);
    float k = stbtt_ScaleForMappingEmToPixels(&fonts[font].info, size);
    lua_pushinteger(L, (int)ceilf(a * k));
    lua_pushinteger(L, (int)ceilf(-d * k));
    return 2;
}

/* Pictures ------------------------------------------------------------------ */

struct image { int w, h; uint8_t *px; /* gray, alpha */ };

static int image_gc(lua_State *L) {
    struct image *m = luaL_checkudata(L, 1, "kt.image");
    free(m->px);
    m->px = NULL;
    return 0;
}

static struct image *new_image(lua_State *L, int w, int h) {
    struct image *m = lua_newuserdata(L, sizeof *m);
    m->w = w;
    m->h = h;
    m->px = NULL;
    luaL_getmetatable(L, "kt.image");
    lua_setmetatable(L, -2);
    m->px = calloc((size_t)w * h, 2);
    if (!m->px) luaL_error(L, "no memory for a picture");
    return m;
}

/* svg(path, w, h) */
static int l_svg(lua_State *L) {
    int w = luaL_checkint(L, 2), h = luaL_checkint(L, 3);
    luaL_argcheck(L, w > 0 && h > 0 && w <= 2000 && h <= 2000, 2, "bad size");
    NSVGimage *svg = nsvgParseFromFile(luaL_checkstring(L, 1), "px", 96);
    if (!svg) return 0;
    if (svg->width <= 0 || svg->height <= 0) { nsvgDelete(svg); return 0; }
    struct image *m = new_image(L, w, h);
    uint8_t *rgba = calloc((size_t)w * h, 4);
    NSVGrasterizer *r = nsvgCreateRasterizer();
    float s = fminf(w / svg->width, h / svg->height);
    if (rgba && r) nsvgRasterize(r, svg, 0, 0, s, rgba, w, h, w * 4);
    for (int i = 0; rgba && i < w * h; i++) {
        uint8_t *p = rgba + i * 4;
        m->px[i * 2] = (p[0] * 77 + p[1] * 150 + p[2] * 29) >> 8;
        m->px[i * 2 + 1] = p[3];
    }
    free(rgba);
    nsvgDeleteRasterizer(r);
    nsvgDelete(svg);
    return 1;
}

/* image(data, w, h): decodes and shrinks a JPEG or PNG, averaging the pixels. */
static int l_image(lua_State *L) {
    size_t n;
    const char *d = luaL_checklstring(L, 1, &n);
    int w = luaL_checkint(L, 2), h = luaL_checkint(L, 3), sw, sh, comp;
    luaL_argcheck(L, w > 0 && h > 0 && w <= 2000 && h <= 2000, 2, "bad size");
    if (!stbi_info_from_memory((const uint8_t *)d, n, &sw, &sh, &comp)) return 0;
    if ((int64_t)sw * sh > 24000000) return 0; /* the Kindle has little memory */
    uint8_t *src = stbi_load_from_memory((const uint8_t *)d, n, &sw, &sh, &comp, 2);
    if (!src) return 0;
    struct image *m = new_image(L, w, h);
    for (int y = 0; y < h; y++) {
        int y0 = (int64_t)y * sh / h, y1 = (int64_t)(y + 1) * sh / h;
        if (y1 <= y0) y1 = y0 + 1;
        for (int x = 0; x < w; x++) {
            int x0 = (int64_t)x * sw / w, x1 = (int64_t)(x + 1) * sw / w;
            if (x1 <= x0) x1 = x0 + 1;
            uint32_t g = 0, a = 0, c = 0;
            for (int j = y0; j < y1; j++)
                for (int i = x0; i < x1; i++, c++) { g += src[(j * sw + i) * 2]; a += src[(j * sw + i) * 2 + 1]; }
            m->px[(y * w + x) * 2] = g / c;
            m->px[(y * w + x) * 2 + 1] = a / c;
        }
    }
    stbi_image_free(src);
    return 1;
}

static int l_image_size(lua_State *L) {
    size_t n;
    const char *d = luaL_checklstring(L, 1, &n);
    int w, h, c;
    if (!stbi_info_from_memory((const uint8_t *)d, n, &w, &h, &c)) return 0;
    lua_pushinteger(L, w);
    lua_pushinteger(L, h);
    return 2;
}

/* draw(image, x, y, dither): photos are dithered to the 16 grays of the panel. */
static int l_draw(lua_State *L) {
    static const uint8_t bayer[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};
    struct image *m = luaL_checkudata(L, 1, "kt.image");
    int x = luaL_checkint(L, 2), y = luaL_checkint(L, 3), dither = lua_toboolean(L, 4);
    if (!m->px) return 0;
    for (int j = 0; j < m->h; j++)
        for (int i = 0; i < m->w; i++) {
            int g = m->px[(j * m->w + i) * 2];
            if (dither) {
                g = (g * 15 * 16 / 255 + bayer[j & 3][i & 3]) / 16;
                g = (g > 15 ? 15 : g) * 17;
            }
            mix(x + i, y + j, g, m->px[(j * m->w + i) * 2 + 1]);
        }
    return 0;
}

/* Input -------------------------------------------------------------------- */

#define BIT_SET(a, b) ((a)[(b) / 8] >> ((b) % 8) & 1)

static int open_touch(void) {
    char path[64], name[128];
    for (int i = 0; i < 16; i++) {
        uint8_t bits[ABS_MAX / 8 + 1] = {0};
        snprintf(path, sizeof path, "/dev/input/event%d", i);
        int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0) continue;
        if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof bits), bits) > 0 && BIT_SET(bits, ABS_MT_POSITION_X)) {
            struct input_absinfo ax = {0}, ay = {0};
            ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &ax);
            ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &ay);
            touch_max_x = ax.maximum;
            touch_max_y = ay.maximum;
            name[0] = 0;
            ioctl(fd, EVIOCGNAME(sizeof name), name);
            /* Keep the taps away from the Amazon screens below. */
            int grabbed = ioctl(fd, EVIOCGRAB, 1) == 0;
            fprintf(stderr, "touch: %s '%s' max %d %d grabbed %d\n", path, name, touch_max_x, touch_max_y, grabbed);
            touch_fd = fd;
            return 0;
        }
        close(fd);
    }
    return -1;
}

static int n_ev;
static void push_touch(lua_State *L, const char *kind, int nx, int ny) {
    int x, y;
    to_canvas(nx, ny, &x, &y);
    lua_createtable(L, 0, 3);
    lua_pushstring(L, kind);
    lua_setfield(L, -2, "kind");
    lua_pushinteger(L, x);
    lua_setfield(L, -2, "x");
    lua_pushinteger(L, y);
    lua_setfield(L, -2, "y");
    lua_rawseti(L, -2, ++n_ev);
}

/* This panel reports the end of a touch only with BTN_TOUCH 0, and never with a tracking id of -1.
 * Both ends are accepted here. Only the first finger counts. */
static void read_touch(lua_State *L) {
    static int down, was_down, px, py, slot;
    struct input_event ev[64];
    ssize_t n;
    while ((n = read(touch_fd, ev, sizeof ev)) > 0)
        for (size_t i = 0; i < n / sizeof *ev; i++) {
            int t = ev[i].type, c = ev[i].code, v = ev[i].value;
            if (t == EV_ABS && c == ABS_MT_SLOT) slot = v;
            else if (t == EV_ABS && slot == 0 && c == ABS_MT_POSITION_X)
                px = touch_max_x > 0 && abs(touch_max_x - nat_w) > 1 ? (int64_t)v * nat_w / (touch_max_x + 1) : v;
            else if (t == EV_ABS && slot == 0 && c == ABS_MT_POSITION_Y)
                py = touch_max_y > 0 && abs(touch_max_y - nat_h) > 1 ? (int64_t)v * nat_h / (touch_max_y + 1) : v;
            else if (t == EV_ABS && slot == 0 && c == ABS_MT_TRACKING_ID) down = v >= 0;
            else if (t == EV_KEY && c == BTN_TOUCH) down = v != 0;
            else if (t == EV_SYN && c == SYN_REPORT) {
                if (down && !was_down) push_touch(L, "down", px, py);
                else if (down) push_touch(L, "move", px, py);
                else if (was_down) push_touch(L, "up", px, py);
                was_down = down;
            }
        }
}

static void read_lines(lua_State *L, int fd) {
    ssize_t n = read(fd, line_buf + line_len, sizeof line_buf - line_len - 1);
    if (n <= 0) {
        lua_createtable(L, 0, 1);
        lua_pushstring(L, "eof");
        lua_setfield(L, -2, "kind");
        lua_rawseti(L, -2, ++n_ev);
        if (fd == child_fd) { close(child_fd); child_fd = -1; waitpid(child_pid, NULL, 0); child_pid = 0; }
        return;
    }
    line_len += n;
    char *start = line_buf, *nl;
    while ((nl = memchr(start, '\n', line_buf + line_len - start))) {
        lua_createtable(L, 0, 2);
        lua_pushstring(L, "line");
        lua_setfield(L, -2, "kind");
        lua_pushlstring(L, start, nl - start);
        lua_setfield(L, -2, "text");
        lua_rawseti(L, -2, ++n_ev);
        start = nl + 1;
    }
    line_len -= start - line_buf;
    memmove(line_buf, start, line_len);
    if (line_len >= (int)sizeof line_buf - 1) line_len = 0;
}

/* poll(seconds): waits for touches or lines of text and returns a list of events. */
static int l_poll(lua_State *L) {
    double wait = luaL_checknumber(L, 1);
    int lines = sim ? 0 : child_fd;
    struct pollfd p[2] = {{sim ? -1 : touch_fd, POLLIN, 0}, {lines, POLLIN, 0}};
    lua_newtable(L);
    n_ev = 0;
    if (poll(p, 2, wait <= 0 ? 0 : wait > 3600 ? 3600000 : (int)ceil(wait * 1000)) <= 0) return 1;
    if (p[0].revents) read_touch(L);
    if (p[1].revents) read_lines(L, lines);
    return 1;
}

/* listen(program, arg...): its output lines arrive through poll. */
static int l_listen(lua_State *L) {
    char *argv[16] = {0};
    int n = lua_gettop(L), pipefd[2];
    luaL_argcheck(L, n >= 1 && n < 16, 1, "bad command");
    for (int i = 0; i < n; i++) argv[i] = (char *)luaL_checkstring(L, i + 1);
    if (child_fd >= 0 || pipe2(pipefd, O_CLOEXEC)) return 0;
    if ((child_pid = fork()) == 0) {
        dup2(pipefd[1], 1);
        execvp(argv[0], argv);
        _exit(127);
    }
    close(pipefd[1]);
    if (child_pid < 0) { close(pipefd[0]); child_pid = 0; return 0; }
    child_fd = pipefd[0];
    lua_pushboolean(L, 1);
    return 1;
}

/* Network ------------------------------------------------------------------ */

static int wait_fd(int fd, int events, double end) {
    double left = end - now();
    struct pollfd p = {fd, events, 0};
    return left > 0 && poll(&p, 1, (int)ceil(left * 1000)) > 0;
}

/* tcp(host, port, request, seconds, max_bytes): sends, then reads until the other side closes. */
static int l_tcp(lua_State *L) {
    size_t n, sent = 0, len = 0, cap = 65536;
    const char *host = luaL_checkstring(L, 1), *port = luaL_checkstring(L, 2), *req = luaL_checklstring(L, 3, &n);
    double end = now() + luaL_checknumber(L, 4);
    size_t max = luaL_checkinteger(L, 5);
    const char *err = "timeout";
    char *buf = NULL;
    struct addrinfo hint = {.ai_socktype = SOCK_STREAM}, *a = NULL;
    if (getaddrinfo(host, port, &hint, &a) || !a) { lua_pushnil(L); lua_pushstring(L, "host not found"); return 2; }
    int fd = socket(a->ai_family, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    int rc = fd < 0 ? -1 : connect(fd, a->ai_addr, a->ai_addrlen);
    freeaddrinfo(a);
    if (rc && errno != EINPROGRESS) { err = strerror(errno); goto fail; }
    if (!wait_fd(fd, POLLOUT, end)) goto fail;
    int soerr = 0;
    socklen_t sl = sizeof soerr;
    getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &sl);
    if (soerr) { err = strerror(soerr); goto fail; }
    while (sent < n) {
        ssize_t k = send(fd, req + sent, n - sent, MSG_NOSIGNAL);
        if (k > 0) sent += k;
        else if (errno != EAGAIN && errno != EINTR) { err = strerror(errno); goto fail; }
        else if (!wait_fd(fd, POLLOUT, end)) goto fail;
    }
    buf = malloc(cap);
    while (buf) {
        if (!wait_fd(fd, POLLIN, end)) goto fail;
        if (len == cap) {
            char *b = realloc(buf, cap *= 2);
            if (!b) { err = "no memory"; goto fail; }
            buf = b;
        }
        ssize_t k = recv(fd, buf + len, cap - len, 0);
        if (k == 0) break;
        if (k < 0) { if (errno == EAGAIN || errno == EINTR) continue; err = strerror(errno); goto fail; }
        if ((len += k) > max) { err = "too large"; goto fail; }
    }
    close(fd);
    lua_pushlstring(L, buf ? buf : "", len);
    free(buf);
    return 1;
fail:
    if (fd >= 0) close(fd);
    free(buf);
    lua_pushnil(L);
    lua_pushstring(L, err);
    return 2;
}

/* Files -------------------------------------------------------------------- */

static int l_dir(lua_State *L) {
    DIR *d = opendir(luaL_checkstring(L, 1));
    if (!d) return 0;
    lua_newtable(L);
    int n = 0;
    for (struct dirent *e; (e = readdir(d));) { lua_pushstring(L, e->d_name); lua_rawseti(L, -2, ++n); }
    closedir(d);
    return 1;
}

static int l_stat(lua_State *L) {
    struct stat s;
    if (stat(luaL_checkstring(L, 1), &s)) return 0;
    lua_pushstring(L, S_ISDIR(s.st_mode) ? "directory" : S_ISREG(s.st_mode) ? "file" : "other");
    lua_pushnumber(L, s.st_size);
    lua_pushnumber(L, s.st_mtime);
    return 3;
}

static int l_mkdir(lua_State *L) {
    lua_pushboolean(L, mkdir(luaL_checkstring(L, 1), 0755) == 0 || errno == EEXIST);
    return 1;
}

static int l_realpath(lua_State *L) {
    char *p = realpath(luaL_checkstring(L, 1), NULL);
    if (!p) return 0;
    lua_pushstring(L, p);
    free(p);
    return 1;
}

/* inflate(data, size): one file of a zip archive. */
static int l_inflate(lua_State *L) {
    size_t n;
    const char *d = luaL_checklstring(L, 1, &n);
    int size = luaL_checkint(L, 2);
    if (size < 0 || size > 64 * 1024 * 1024) return 0;
    char *out = malloc(size + 1);
    int got = out ? stbi_zlib_decode_noheader_buffer(out, size, d, n) : -1;
    if (got == size) lua_pushlstring(L, out, size); else lua_pushnil(L);
    free(out);
    return 1;
}

static int l_now(lua_State *L) { lua_pushnumber(L, now()); return 1; }

static const luaL_Reg api[] = {
    {"refresh", l_refresh}, {"rotate", l_rotate}, {"size", l_size}, {"shot", l_shot}, {"rect", l_rect},
    {"round", l_round}, {"invert", l_invert}, {"font", l_font}, {"text_width", l_text_width}, {"text", l_text},
    {"ascent", l_ascent}, {"svg", l_svg}, {"image", l_image}, {"image_size", l_image_size}, {"draw", l_draw},
    {"poll", l_poll}, {"listen", l_listen}, {"tcp", l_tcp}, {"dir", l_dir}, {"stat", l_stat}, {"mkdir", l_mkdir},
    {"realpath", l_realpath}, {"inflate", l_inflate}, {"now", l_now}, {NULL, NULL}};

static volatile sig_atomic_t quit;
static void on_signal(int s) { (void)s; quit = 1; }
static int l_quitting(lua_State *L) { lua_pushboolean(L, quit); return 1; }

static int traceback(lua_State *L) {
    lua_getglobal(L, "debug");
    lua_getfield(L, -1, "traceback");
    lua_pushvalue(L, 1);
    lua_pushinteger(L, 2);
    lua_call(L, 2, 1);
    return 1;
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: kt main.lua\n"); return 2; }
    sim = getenv("KT_SIM") != NULL;
    struct sigaction sa = {.sa_handler = on_signal};
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);
    if (!sim && (open_fb() || open_touch())) { fprintf(stderr, "no screen or touch: %s\n", strerror(errno)); return 1; }
    canvas = malloc((size_t)nat_w * nat_h);
    if (!canvas) return 1;
    memset(canvas, 0xFF, (size_t)nat_w * nat_h);

    lua_State *L = luaL_newstate();
    luaL_openlibs(L);
    luaL_newmetatable(L, "kt.image");
    lua_pushcfunction(L, image_gc);
    lua_setfield(L, -2, "__gc");
    lua_newtable(L);
    lua_pushcfunction(L, image_gc);
    lua_setfield(L, -2, "free");
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);
    luaL_register(L, "kt", api);
    lua_pushcfunction(L, l_quitting);
    lua_setfield(L, -2, "quitting");
    lua_pushboolean(L, sim);
    lua_setfield(L, -2, "sim");
    lua_pop(L, 1);
    lua_pushcfunction(L, traceback);
    int rc = luaL_loadfile(L, argv[1]) || lua_pcall(L, 0, 0, 1);
    if (rc) fprintf(stderr, "%s\n", lua_tostring(L, -1));
    if (child_pid > 0) kill(child_pid, SIGTERM);
    lua_close(L);
    return rc;
}
