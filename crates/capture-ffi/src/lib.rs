use std::{ffi::c_void, slice, str};

use capture_core::editor::{Editor, Mark, Tool};
use capture_core::geometry::{Point, Rect};
use capture_core::redact::{self, Observation};
use capture_core::stitch::Stitch;

type MarkSink =
    extern "C" fn(*mut c_void, u32, u32, f64, Rect, *const Point, usize, *const u8, usize);
type PreviewSink = extern "C" fn(*mut c_void, *const u8, usize, usize, bool);

#[repr(C)]
pub struct OcrLine {
    rect: Rect,
    text: *const u8,
    len: usize,
    kind: u32,
}

unsafe fn text_at<'a>(data: *const u8, len: usize) -> &'a str {
    if len == 0 {
        return "";
    }
    // The bridge keeps each byte buffer valid until the native call returns.
    str::from_utf8(unsafe { slice::from_raw_parts(data, len) }).unwrap_or_default()
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_new(w: f64, h: f64) -> *mut Editor {
    Box::into_raw(Box::new(Editor::new(w, h)))
}

/// # Safety
/// Pass an owned editor handle returned by tc_editor_new, once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_editor_free(editor: *mut Editor) {
    // The native view owns this allocation and relinquishes it once on deinit.
    drop(unsafe { Box::from_raw(editor) });
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_state(editor: &Editor) -> Rect {
    editor.selection
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_dragging(editor: &Editor) -> bool {
    editor.dragging()
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_has_marks(editor: &Editor) -> bool {
    !editor.groups.is_empty()
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_select(editor: &mut Editor, rect: Rect) {
    editor.select(rect);
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_config(editor: &mut Editor, tool: u32, rgba: u32, width: f64) {
    editor.tool = Tool::interactive(tool);
    editor.color = rgba;
    editor.width = width;
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_event(editor: &mut Editor, phase: u32, p: Point) {
    match phase {
        0 => editor.start(p),
        1 => editor.update(p),
        2 => editor.finish(p),
        _ => {}
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_history(editor: &mut Editor, redo: bool) {
    if redo {
        editor.redo();
    } else {
        editor.undo();
    }
}

/// # Safety
/// For a nonzero length, text must point to that many readable bytes for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_editor_text(
    editor: &mut Editor,
    p: Point,
    text: *const u8,
    len: usize,
) {
    editor.insert_text(p, unsafe { text_at(text, len) }.to_owned());
}

/// # Safety
/// For a nonzero length, lines must point to that many valid entries. Each text span must remain readable until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_editor_ocr(
    editor: &mut Editor,
    action: u32,
    lines: *const OcrLine,
    len: usize,
) -> usize {
    if len == 0 {
        return 0;
    }
    // The bridge supplies a temporary array and borrows it across this call only.
    let lines = unsafe { slice::from_raw_parts(lines, len) };
    let marks: Vec<Mark> = if action == 9 {
        lines
            .iter()
            .filter_map(|line| {
                let text = unsafe { text_at(line.text, line.len) };
                let bounds = line.rect.intersect(editor.selection);
                (bounds.has_area() && !text.is_empty()).then(|| Mark {
                    tool: Tool::Translation,
                    color: editor.color,
                    width: 0.0,
                    bounds,
                    points: Vec::new(),
                    text: text.to_owned(),
                })
            })
            .collect()
    } else {
        let observations: Vec<_> = lines
            .iter()
            .map(|line| Observation {
                rect: line.rect,
                text: unsafe { text_at(line.text, line.len) },
                kind: line.kind,
            })
            .collect();
        redact::masks(&observations, editor.selection)
            .into_iter()
            .map(|bounds| Mark {
                tool: Tool::Redact,
                color: editor.color,
                width: 0.0,
                bounds,
                points: Vec::new(),
                text: String::new(),
            })
            .collect()
    };
    let count = marks.len();
    editor.commit(marks);
    count
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_editor_render(
    editor: &Editor,
    ctx: *mut c_void,
    draw: MarkSink,
    preview: bool,
) {
    let marks = editor
        .groups
        .iter()
        .flatten()
        .chain(editor.preview().filter(|_| preview));
    for m in marks {
        draw(
            ctx,
            m.tool as u32,
            m.color,
            m.width,
            m.bounds,
            m.points.as_ptr(),
            m.points.len(),
            m.text.as_ptr(),
            m.text.len(),
        );
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_stitch_new(width: usize, height: usize) -> *mut Stitch {
    Stitch::new(width, height).map_or(std::ptr::null_mut(), |s| Box::into_raw(Box::new(s)))
}

/// # Safety
/// The input frame must point to len readable bytes for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_stitch_push(
    stitch: &mut Stitch,
    data: *const u8,
    len: usize,
    row_bytes: usize,
    direction: i32,
) -> i32 {
    // The bridge owns this immutable frame for the duration of the call.
    stitch.push(
        unsafe { slice::from_raw_parts(data, len) },
        row_bytes,
        direction,
    )
}

#[unsafe(no_mangle)]
pub extern "C" fn tc_stitch_preview(stitch: &Stitch, ctx: *mut c_void, send: PreviewSink) {
    let pixels = stitch.pixels();
    send(
        ctx,
        pixels.as_ptr(),
        pixels.len(),
        stitch.height(),
        stitch.reversed(),
    );
}

/// # Safety
/// Pass an owned stitch handle once. Release the returned buffer using tc_pixels_free with the reported length and capacity.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_stitch_finish(
    stitch: *mut Stitch,
    len: &mut usize,
    cap: &mut usize,
) -> *mut u8 {
    // Ownership moves from the bridge's stitch handle to the output pixel buffer.
    let pixels = unsafe { Box::from_raw(stitch) }.into_pixels();
    let (ptr, pixel_len, pixel_cap) = pixels.into_raw_parts();
    *len = pixel_len;
    *cap = pixel_cap;
    ptr
}

/// # Safety
/// Pass an owned stitch handle returned by tc_stitch_new, once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_stitch_free(stitch: *mut Stitch) {
    drop(unsafe { Box::from_raw(stitch) });
}

/// # Safety
/// The pointer, length and capacity must be the original values returned by tc_stitch_finish and released once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tc_pixels_free(data: *mut u8, len: usize, cap: usize) {
    drop(unsafe { Vec::from_raw_parts(data, len, cap) });
}
