#version 430 core
layout(location = 0) in vec3 position;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec2 uv0;
layout(location = 3) in vec2 uv1;
layout(location = 4) in vec4 color;

uniform vec3 eye, rightAxis, upAxis, forward;
uniform vec2 resolution;
uniform vec3 lens; // pixels per unit, near, far (zero is unbounded)
uniform bool parallel;

out vec3 smoothNormal, tint;
out vec2 firstUV, secondUV;
out float axial;

void main() {
    vec3 v = position - eye;
    axial = dot(v, forward);
    // Negative screen Y puts the top row first in glReadPixels.
    vec2 xy = vec2(dot(v, rightAxis), -dot(v, upAxis)) * (2.0 * lens.x / resolution);
    gl_Position = parallel ? vec4(xy, 0.0, 1.0)
                           : vec4(xy, axial - 2.0 * lens.y, axial);
    smoothNormal = normal;
    tint = color.rgb;
    firstUV = uv0;
    secondUV = uv1;
}
