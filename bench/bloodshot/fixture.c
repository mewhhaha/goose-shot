// One common, lossless geometry input for both renderers. No timed work here.
// Output: little-endian uint32 vertexCount, indexCount, vertices, uint32 indices.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct { float x,y,z,nx,ny,nz,u,v; } Vertex;
typedef struct { double radius, height; } Point;
static Vertex *vertices;
static uint32_t *indices, nv, ni, vertex_count, index_count;
static unsigned segments = 144;

static const Point vase[] = {
    {0,.04}, {.38,.04}, {.42,.02}, {.43,0}, {.49,0}, {.51,.02},
    {.52,.09}, {.57,.20}, {.69,.38}, {.78,.6}, {.82,.86}, {.83,1.08},
    {.81,1.27}, {.75,1.46}, {.63,1.66}, {.48,1.84}, {.38,2}, {.33,2.13},
    {.32,2.28}, {.34,2.44}, {.365,2.49}, {.36,2.51}, {.31,2.51}, {.30,2.49},
    {.27,2.29}, {.28,2.12}, {.33,1.97}, {.43,1.81}, {.58,1.63},
    {.70,1.44}, {.76,1.26}, {.78,1.08}, {.76,.87}, {.69,.59}, {.52,.29},
    {.39,.17}, {0,.17}
};
static const Point bowl[] = {
    {0,.04}, {.33,.04}, {.34,0}, {.4,0}, {.416,.02}, {.43,.105},
    {.58,.16}, {.73,.245}, {.845,.36}, {.93,.51}, {.975,.67}, {.98,.75},
    {.973,.77}, {.942,.77}, {.933,.75}, {.92,.65}, {.88,.52}, {.79,.38},
    {.67,.27}, {.51,.19}, {.34,.16}, {0,.16}
};
static const Point beaker[] = {
    {0,.035}, {.42,.035}, {.43,0}, {.49,0}, {.50,.012}, {.51,.07},
    {.56,.12}, {.60,.24}, {.625,.65}, {.648,1.16}, {.65,1.27}, {.646,1.285},
    {.63,1.29}, {.607,1.28}, {.60,1.26}, {.56,.35}, {.54,.23},
    {.51,.165}, {.42,.137}, {0,.137}
};

static void vertex(Vertex v) {
    if (nv == vertex_count) abort();
    vertices[nv++] = v;
}

static void triangle(uint32_t a, uint32_t b, uint32_t c) {
    if (ni + 3 > index_count || a >= nv || b >= nv || c >= nv) abort();
    indices[ni++] = a;
    indices[ni++] = b;
    indices[ni++] = c;
}

static void lathe(const Point *p, unsigned n, double cx, double cz) {
    uint32_t prev = 0;
    for (unsigned i = 0; i < n; ++i) {
        uint32_t start = nv;
        Point a = p[i ? i - 1 : i], b = p[i + 1 < n ? i + 1 : i];
        double dr = b.radius - a.radius, dh = b.height - a.height;
        double len = hypot(dr, dh);
        for (unsigned j = 0; j < (p[i].radius ? segments : 1); ++j) {
            double theta = 6.283185307179586 * j / segments;
            double x = cos(theta), z = sin(theta);
            vertex((Vertex){cx + p[i].radius*x, p[i].height, cz + p[i].radius*z,
                            dh*x/len, -dr/len, dh*z/len, (double)j/segments, (double)i/(n-1)});
        }
        if (i) {
            for (unsigned j = 0; j < segments; ++j) {
                unsigned k = (j+1) % segments;
                if (p[i].radius)
                    triangle(prev + (p[i-1].radius ? j : 0), start+j, start+k);
                if (p[i-1].radius)
                    triangle(prev+j, start + (p[i].radius ? k : 0), prev+k);
            }
        }
        prev = start;
    }
}

#define COUNT(xs) (sizeof(xs)/sizeof(*(xs)))

int main(int argc, char **argv) {
    if (argc < 2 || argc > 3) {
        fprintf(stderr, "usage: %s output.mesh [segments]\n", argv[0]);
        return 2;
    }
    if (argc == 3) {
        char *end;
        unsigned long value = strtoul(argv[2], &end, 10);
        if (*end || value < 3 || value > 4096) {
            fprintf(stderr, "segments must be between 3 and 4096\n");
            return 2;
        }
        segments = (unsigned)value;
    }
    // Each profile starts and ends at a single pole, all other rows are rings.
    unsigned rings = COUNT(vase) + COUNT(bowl) + COUNT(beaker) - 6;
    vertex_count = rings * segments + 6 + 4;
    index_count = 3 * (2 * rings * segments + 2);
    vertices = malloc(sizeof(Vertex) * vertex_count);
    indices = malloc(sizeof(uint32_t) * index_count);
    if (!vertices || !indices) {
        fprintf(stderr, "cannot allocate fixture\n");
        return 1;
    }
    lathe(vase, COUNT(vase), -.25, -.8);
    lathe(bowl, COUNT(bowl), 1.53, .58);
    lathe(beaker, COUNT(beaker), -1.72, .52);
    uint32_t base = nv;
    vertex((Vertex){-6,0,-8, 0,1,0, 0,0});
    vertex((Vertex){-6,0, 5, 0,1,0, 0,1});
    vertex((Vertex){ 6,0, 5, 0,1,0, 1,1});
    vertex((Vertex){ 6,0,-8, 0,1,0, 1,0});
    triangle(base, base+1, base+2);
    triangle(base, base+2, base+3);
    if (nv != vertex_count || ni != index_count) abort();

    const uint32_t header[] = {nv,ni};
    FILE *f = fopen(argv[1], "wb");
    if (!f || fwrite(header, sizeof header, 1, f) != 1 ||
        fwrite(vertices, sizeof(Vertex), nv, f) != nv ||
        fwrite(indices, sizeof(uint32_t), ni, f) != ni || fclose(f)) {
        perror(argv[1]);
        return 1;
    }
    free(vertices);
    free(indices);
    fprintf(stderr, "%s: %u vertices, %u triangles\n", argv[1], nv, ni/3);
    return 0;
}
