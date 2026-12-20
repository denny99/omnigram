// Messenger (Präsentation): 2.5D-Parallaxe eines Bühnenbilds (Port von
// D&D Studio app/players_motion.js). Jedes Pixel der Box wird zuerst über
// uXf in Bild-uv umgerechnet (Ken Burns, BoxFit.cover), dann wird der
// Quellpunkt p gesucht, dessen um die Tiefe verschobener Ort q ist: einige
// Fixpunktschritte p = q - uOff * (tiefe(p) - uFocus).
#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec4 uXf;
uniform vec2 uOff;
uniform float uFocus;
uniform sampler2D uPicture;
uniform sampler2D uDepth;

out vec4 fragColor;

void main() {
  vec2 v = FlutterFragCoord().xy / uSize;
  vec2 q = v * uXf.xy + uXf.zw;
  vec2 p = q;
  for (int i = 0; i < 5; i++) {
    float d = texture(uDepth, clamp(p, 0.0, 1.0)).r;
    p = q - uOff * (d - uFocus);
  }
  // Außerhalb des Bilds bleibt es klar (ohne zweites return: Windows).
  float inside = step(0.0, q.x) * step(0.0, q.y) * step(q.x, 1.0) *
      step(q.y, 1.0);
  fragColor = texture(uPicture, clamp(p, 0.0, 1.0)) * inside;
}
