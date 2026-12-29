// Feed a known mesh through Bloodshot's unmodified Linux Scene3D backend.
// The same fixture and camera drive Goose. Timings exclude loading and writing.
#define _POSIX_C_SOURCE 200809L
#include "transport.h"
#include <stdio.h>
#include <time.h>

static void check(const char *err) {
    if (err) {
        fprintf(stderr, "reference: %s\n", err);
        exit(1);
    }
}

static unsigned number(const char *s, unsigned limit) {
    char *end;
    unsigned long n = strtoul(s, &end, 10);
    if (*end || n == 0 || n > limit) check("invalid positive integer or out of range");
    return (unsigned)n;
}

static double now_ms(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) check("clock_gettime failed");
    return 1000. * t.tv_sec + 1e-6 * t.tv_nsec;
}

typedef struct {
    uint32_t nv, ni;
    float *vertices;
    uint32_t *indices;
} Fixture;

static Fixture read_fixture(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) check("cannot open mesh input");
    uint32_t header[2];
    if (fread(header, sizeof header, 1, f) != 1) check("missing mesh header");
    uint32_t nv = header[0], ni = header[1];
    if (!nv || !ni || ni % 3 || nv > BS_DYN_MESH_MAX_VERTS || ni > BS_DYN_MESH_MAX_INDICES)
        check("invalid mesh dimensions");
    float *vertices = malloc(8 * sizeof(float) * nv);
    uint32_t *indices = malloc(sizeof(uint32_t) * ni);
    if (!vertices || !indices) check("allocation failed");
    if (fread(vertices, sizeof(float) * 8, nv, f) != nv ||
        fread(indices, sizeof(uint32_t), ni, f) != ni || fgetc(f) != EOF ||
        ferror(f) || fclose(f)) check("invalid mesh data");
    return (Fixture){nv, ni, vertices, indices};
}

static void prepare(Scene *scene, Fixture data, bool depth, bool lambert, unsigned spp) {
    // All values are linear. No shutter, environment, denoise or adaptive sampling.
    float p[CameraWords + 2*DrawWords] = {
        [BS_CAM_EYE_X]=2, [BS_CAM_EYE_Y]=3, [BS_CAM_EYE_Z]=7,
        [BS_CAM_TARGET_Y]=.9f, [BS_CAM_TAN_HALF_FOV]=tanf(15*RAD),
        [BS_CAM_FOCUS]=7, [BS_CAM_CLOSE_FOCUS]=7,
        [BS_CAM_SPP]=spp, [BS_CAM_BOUNCES]=1, [BS_CAM_EXPOSURE]=1,
        [BS_CAM_MIN_SPP]=1, [BS_CAM_PHI_N]=1, [BS_CAM_PHI_Z]=1,
        [BS_CAM_DOME_POWER]=1, [BS_CAM_AIR_DISTANCE]=1,
        [BS_CAM_AIR_STEPS]=1, [BS_CAM_AIR_FREQUENCY]=1, [BS_CAM_HDRI_PROB]=.5f
    };
    Material clay = {
        .x={1,0,0,0}, .y={0,1,0,0}, .z={0,0,1,0}, .origin={0,0,0,1},
        .close_x={1,0,0,0}, .close_y={0,1,0,0}, .close_z={0,0,1,0},
        .base={.219f,.415f,.36f,.55f}, .medium={0,0,0,1},
        .maps={0,0,0,1}, .pbr={0,0,0,1},
        .coat={1,1,1,1.5f}, .film={0,1.5f,0,lambert ? 1.f : 1.5f},
        .surface={0,0,1,1}, .spec_tint={1,1,1,1}
    };
    Material lamp = clay;
    lamp.origin = (V4){-3,5,4,0};
    lamp.emit = (V4){100,90,80,0};
    lamp.finish.w = BS_DRAW_POINT_LIGHT;
    lamp.cone = (V4){1,-1,1e-8f,0};
    lamp.lamp.w = 1;
    memcpy(p + CameraWords, &clay, sizeof clay);
    memcpy(p + CameraWords + DrawWords, &lamp, sizeof lamp);
    uint32_t span[] = {0, data.nv, 0, data.ni};
    Input in = {.v=data.vertices, .i=data.indices, .s=span, .p=p,
                .nv=data.nv * 8, .ni=data.ni, .ns=4,
                .np=CameraWords + (depth ? 1 : 2)*DrawWords};
    check(pt_prepare(scene, in, NULL, 0));
}

typedef struct {
    World world;
    Lens lens;
    unsigned width, height;
    float *out;
} Depth;

static void depth_row(void *context, unsigned y) {
    Depth *d = context;
    const World *w = &d->world;
    for (unsigned x = 0; x < d->width; ++x) {
        Ray r = pt_primary(d->lens, w->c, x+.5f, y+.5f, d->width, d->height, (Net){0});
        Hit h = pt_hit(w, r, 0, Primary, 0, FLT_MAX);
        d->out[y*d->width+x] = found(h) ? h.t * dot(r.d, d->lens.fwd) : 0;
    }
}

int main(int argc, char **argv) {
    if (argc != 8 || (strcmp(argv[1], "depth") && strcmp(argv[1], "rgb") &&
                     strcmp(argv[1], "lambert"))) {
        fprintf(stderr, "usage: %s depth|rgb|lambert input.mesh output.f32 width height spp repeats\n", argv[0]);
        return 2;
    }
    const bool depth = !strcmp(argv[1], "depth"), lambert = !strcmp(argv[1], "lambert");
    const unsigned width = number(argv[4], 32768), height = number(argv[5], 32768);
    const unsigned spp = number(argv[6], 1024), repeats = number(argv[7], 1000);
    if (depth && spp != 1) check("depth uses one pixel-center sample");
    const size_t count = (size_t)width * height;
    if (count > 33554432) check("image too large");
    if (setenv("BLOODSHOT_TRACE", "cpu", 1)) check("cannot select CPU tracer");
    Fixture data = read_fixture(argv[2]);
    float *out = malloc(sizeof(float) * count * (depth ? 1 : 4));
    if (!out) check("image allocation failed");
    Scene scene = {0};
    Depth job = {.width=width, .height=height, .out=out};
    double start = now_ms();
    prepare(&scene, data, depth, lambert, spp);
    if (depth) {
        check(pt_world(&job.world, &scene, scene.packet));
        pt_specialize(&job.world); // enables the native four-wide packed BVH
        job.lens = pt_lens(scene.packet, 0);
    }
    double setup_ms = now_ms() - start;
    free(data.vertices);
    free(data.indices);

    double ms[1001];
    for (unsigned i = 0; i <= repeats; ++i) {
        start = now_ms();
        if (depth) bs_rows(height, depth_row, &job);
        else check(pt_render(&scene, width, height, NULL, out));
        ms[i] = now_ms() - start;
    }
    if (depth) pt_release(&job.world);
    else {
        // Discard the fourth channel, which carries sample variance.
        for (size_t i = 0; i < count; ++i)
            for (size_t c = 0; c < 3; ++c) out[3*i+c] = out[4*i+c];
    }
    size_t words = count * (depth ? 1 : 3);
    FILE *f = fopen(argv[3], "wb");
    if (!f || fwrite(out, sizeof(float), words, f) != words || fclose(f))
        check("cannot save rendered image");
    free(out);
    // This benchmark stages one static mesh, an empty image bank and no history.
    pt_free_tree(&scene.bank.meshes[0].tree);
    free(scene.bank.meshes);
    free(scene.bank.vertices);
    free(scene.bank.indices);
    free(scene.bank.spans);
    free(scene.packet);
    free(scene.maps);

    printf("{\"mode\":\"%s\",\"width\":%u,\"height\":%u,\"spp\":%u,\"vertices\":%u,"
           "\"triangles\":%u,\"setup_ms\":%.6f,\"warmup_ms\":%.6f,\"times_ms\":[",
           argv[1], width, height, spp, data.nv, data.ni/3, setup_ms, ms[0]);
    for (unsigned i = 1; i <= repeats; ++i) printf("%s%.6f", i == 1 ? "" : ",", ms[i]);
    puts("]}");
    return 0;
}
