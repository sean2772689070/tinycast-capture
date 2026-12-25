#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct { double x, y; } TCPoint;
typedef struct { double x, y, w, h; } TCRect;
typedef struct { TCRect rect; const uint8_t *text; size_t len; uint32_t kind; } TCOcrLine;
typedef struct TCEditor TCEditor;
typedef struct TCStitch TCStitch;

typedef void (*TCMarkSink)(void *, uint32_t, uint32_t, double, TCRect,
                           const TCPoint *, size_t, const uint8_t *, size_t);
typedef void (*TCPreviewSink)(void *, const uint8_t *, size_t, size_t, bool);

TCEditor *tc_editor_new(double width, double height);
void tc_editor_free(TCEditor *);
TCRect tc_editor_state(const TCEditor *);
bool tc_editor_dragging(const TCEditor *);
bool tc_editor_has_marks(const TCEditor *);
void tc_editor_select(TCEditor *, TCRect);
void tc_editor_config(TCEditor *, uint32_t tool, uint32_t rgba, double width);
void tc_editor_event(TCEditor *, uint32_t phase, TCPoint);
void tc_editor_history(TCEditor *, bool redo);
void tc_editor_text(TCEditor *, TCPoint, const uint8_t *, size_t);
size_t tc_editor_ocr(TCEditor *, uint32_t action, const TCOcrLine *, size_t);
void tc_editor_render(const TCEditor *, void *, TCMarkSink, bool preview);

TCStitch *tc_stitch_new(size_t width, size_t height);
int32_t tc_stitch_push(TCStitch *, const uint8_t *, size_t, size_t row_bytes, int32_t direction);
void tc_stitch_preview(const TCStitch *, void *, TCPreviewSink);
uint8_t *tc_stitch_finish(TCStitch *, size_t *length, size_t *capacity);
void tc_stitch_free(TCStitch *);
void tc_pixels_free(uint8_t *, size_t length, size_t capacity);
