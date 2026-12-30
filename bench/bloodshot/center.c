// Validation only. This executable never supplies a benchmark timing.
// Reuse the exact fixture and include Bloodshot's unedited integrator to
// access the private path() used in pixels(). Link without integrate.o.
#define main reference_main
#include "reference.c"
#undef main
#include "integrate.c"

static void save(const char *file, const float *data, size_t count) {
    FILE *f = fopen(file, "wb");
    if (!f || fwrite(data, sizeof(float), count, f) != count || fclose(f))
        check("failed to write RGB output");
}

static V sample(const Exposure *e, unsigned x, unsigned y, bool center) {
    const float *c = e->world->c;
    unsigned pixel = y * e->width + x;
    Net n = {hash32(pixel + (uint32_t)c[BS_CAM_SAMPLE_TICK] * 0x9e3779b9u), 0, (e->control & White) != 0};
    float u = center ? .5f : draw(n, 0), v = center ? .5f : draw(n, 1);
    Ray r = pt_primary(e->lens, c, x+u, y+v, e->width, e->height, n);
    Guide g = {.tint=rgb(1), .rough=-1, .id=UINT32_MAX, .z=60000};
    float meter = 0;
    V value = path(true, e, pixel, r, e->lens, draw(n, 2), n, NULL, &g, 1, &meter,
                   NULL, NULL, NULL);
    if (!finite3(value)) check("nonfinite path sample");
    return vmin(vmax(value * c[BS_CAM_EXPOSURE], rgb(0)), rgb(65000));
}

int main(int argc, char **argv) {
    if (argc != 6) {
        fprintf(stderr, "usage: %s input.mesh jittered.f32 centered.f32 width height\n", argv[0]);
        return 2;
    }
    unsigned w = number(argv[4], 32768), h = number(argv[5], 32768);
    size_t count = (size_t)w*h;
    if (count > 33554432) check("image too large");
    if (setenv("BLOODSHOT_TRACE", "cpu", 1)) check("cannot select CPU tracer");
    Fixture data = read_fixture(argv[1]);
    Scene scene = {0};
    prepare(&scene, data, false, false, 1);
    free(data.vertices);
    free(data.indices);

    // Normal public frame first, including its initialization of GGX and Sobol.
    float *regular = malloc(4*count*sizeof(float));
    float *centered = malloc(3*count*sizeof(float));
    if (!regular || !centered) check("allocation failed");
    check(pt_render(&scene, w, h, NULL, regular));

    World world;
    check(pt_world(&world, &scene, scene.packet));
    pt_specialize(&world);
    Exposure e = {.world=&world, .width=w, .height=h, .roi_w=w, .roi_h=h,
                  .control=scene.control, .lens=pt_lens(scene.packet, 0)};
    check(pt_bake(&e));
    check(pt_seed_di(&e));
    if ((e.control & Generic) || world.orbit || world.glass || world.fire || e.di ||
        e.grid || world.panes || world.mediums || world.stellar || haze(world.c) ||
        e.lens.radius || world.c[BS_CAM_CLOSE_TAN_HALF_FOV] || world.c[BS_CAM_BOUNCES] != 1)
        check("expected fixture's static, one-bounce direct CPU path");

    // Refuse to emit a centered frame unless the original sampling coordinates
    // reproduce every RGB byte of the public one-sample render.
    for (unsigned y = 0; y < h; ++y) {
        for (unsigned x = 0; x < w; ++x) {
            size_t i = (size_t)y*w+x;
            V jitter = sample(&e, x, y, false);
            if (memcmp(regular+4*i, &jitter, 3*sizeof(float)))
                check("private path differs from pt_render at the original jitter");
            V center = sample(&e, x, y, true);
            memcpy(centered+3*i, &center, 3*sizeof(float));
            memmove(regular+3*i, regular+4*i, 3*sizeof(float));
        }
    }
    save(argv[2], regular, 3*count);
    save(argv[3], centered, 3*count);
    pt_release(&world);
    pt_free_tree(&scene.bank.meshes[0].tree);
    free(scene.bank.meshes);
    free(scene.bank.vertices);
    free(scene.bank.indices);
    free(scene.bank.spans);
    free(scene.packet);
    free(scene.maps);
    free(regular);
    free(centered);
    return 0;
}
