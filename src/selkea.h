#ifndef HEADPHONER_SELKEA_H
#define HEADPHONER_SELKEA_H
// Selkeä tokens for AppKit, read from tokens.json (comfortable density).
// Selkeä generates only SwiftUI (SelkeaTokens.swift), so the names are kept
// here by hand. The presets window is edited, so it is a settings surface:
// comfortable density, not monitor (Selkeä, Small surfaces).
#include <CoreGraphics/CGBase.h>

// Type: text-xs … text-lg. Weights 400, 500, 600 only.
static const CGFloat SelkeaTextXs=12;   // regular: help, meta
static const CGFloat SelkeaTextSm=13;   // medium: labels, names
static const CGFloat SelkeaTextMd=14;   // regular: body
static const CGFloat SelkeaTextLg=17;   // semibold: title

// Spacing: space-1 … space-6.
static const CGFloat SelkeaSpace1=2;
static const CGFloat SelkeaSpace2=4;
static const CGFloat SelkeaSpace3=6;
static const CGFloat SelkeaSpace4=8;
static const CGFloat SelkeaSpace5=12;
static const CGFloat SelkeaSpace6=16;

// Form grid (form-label-w, row-gap) and motion (dur-base, seconds).
static const CGFloat SelkeaFormLabelW=200;
static const CGFloat SelkeaRowGap=10;
static const double SelkeaDurBase=.14;
#endif
