use crate::geometry::{Point, Rect};

#[repr(u32)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Tool {
    Select = 0,
    Rectangle = 1,
    Ellipse = 2,
    Arrow = 3,
    Pen = 4,
    Mosaic = 5,
    Text = 6,
    Sticker = 7,
    Redact = 8,
    Translation = 9,
}

impl Tool {
    pub fn interactive(value: u32) -> Self {
        match value {
            1 => Self::Rectangle,
            2 => Self::Ellipse,
            3 => Self::Arrow,
            4 => Self::Pen,
            5 => Self::Mosaic,
            6 => Self::Text,
            7 => Self::Sticker,
            _ => Self::Select,
        }
    }
}

pub struct Mark {
    pub tool: Tool,
    pub color: u32,
    pub width: f64,
    pub bounds: Rect,
    pub points: Vec<Point>,
    pub text: String,
}

impl Mark {
    fn new(tool: Tool, point: Point, color: u32, width: f64) -> Self {
        Self {
            tool,
            color,
            width,
            bounds: Rect::between(point, point),
            points: vec![point],
            text: String::new(),
        }
    }

    fn update(&mut self, point: Point) {
        if self.tool == Tool::Pen {
            let last = self.points[self.points.len() - 1];
            if (point.x - last.x).abs() + (point.y - last.y).abs() >= 1.0 {
                self.points.push(point);
            }
            return;
        }
        self.bounds = Rect::between(self.points[0], point);
        self.points.truncate(1);
        self.points.push(point);
    }

    fn visible(&self) -> bool {
        match self.tool {
            Tool::Pen => self.points.len() > 1,
            Tool::Arrow => self.points.get(1).is_some_and(|p| *p != self.points[0]),
            _ => self.bounds.has_area(),
        }
    }
}

enum Drag {
    New(Point),
    Move { hit: Point, initial: Rect },
    Resize { initial: Rect, x: i8, y: i8 },
    Mark(Mark),
}

pub struct Editor {
    pub area: Rect,
    pub selection: Rect,
    pub tool: Tool,
    pub color: u32,
    pub width: f64,
    pub groups: Vec<Vec<Mark>>,
    redo: Vec<Vec<Mark>>,
    drag: Option<Drag>,
}

impl Editor {
    pub fn new(w: f64, h: f64) -> Self {
        Self {
            area: Rect {
                x: 0.0,
                y: 0.0,
                w,
                h,
            },
            selection: Rect::default(),
            tool: Tool::Select,
            color: 0xef4444ff,
            width: 3.0,
            groups: Vec::new(),
            redo: Vec::new(),
            drag: None,
        }
    }

    pub fn dragging(&self) -> bool {
        self.drag.is_some()
    }

    pub fn preview(&self) -> Option<&Mark> {
        match &self.drag {
            Some(Drag::Mark(mark)) if mark.visible() => Some(mark),
            _ => None,
        }
    }

    pub fn commit(&mut self, marks: Vec<Mark>) {
        if !marks.is_empty() {
            self.groups.push(marks);
            self.redo.clear();
        }
    }

    fn reset_marks(&mut self) {
        self.groups.clear();
        self.redo.clear();
    }

    pub fn undo(&mut self) {
        if let Some(group) = self.groups.pop() {
            self.redo.push(group);
        }
    }

    pub fn redo(&mut self) {
        if let Some(group) = self.redo.pop() {
            self.groups.push(group);
        }
    }

    pub fn select(&mut self, rect: Rect) {
        self.selection = rect.intersect(self.area);
        self.reset_marks();
    }

    pub fn start(&mut self, point: Point) {
        let point = self.area.clamp(point);
        let rect = self.selection;
        self.drag = Some(
            if rect.has_area() && rect.contains(point) && self.tool != Tool::Select {
                Drag::Mark(Mark::new(self.tool, point, self.color, self.width))
            } else {
                let x = edge(point.x, rect.x, rect.right());
                let y = edge(point.y, rect.y, rect.bottom());
                let near = (rect.x - 6.0..=rect.right() + 6.0).contains(&point.x)
                    && (rect.y - 6.0..=rect.bottom() + 6.0).contains(&point.y);
                if rect.has_area() && near && (x != 0 || y != 0) {
                    Drag::Resize {
                        initial: rect,
                        x,
                        y,
                    }
                } else if rect.has_area() && rect.contains(point) {
                    Drag::Move {
                        hit: point,
                        initial: rect,
                    }
                } else {
                    self.select(Rect::between(point, point));
                    Drag::New(point)
                }
            },
        );
    }

    pub fn update(&mut self, point: Point) {
        let point = self.area.clamp(point);
        match &mut self.drag {
            Some(Drag::New(start)) => self.selection = Rect::between(*start, point),
            Some(Drag::Move { hit, initial }) => {
                self.selection.x =
                    (initial.x + point.x - hit.x).clamp(0.0, self.area.w - initial.w);
                self.selection.y =
                    (initial.y + point.y - hit.y).clamp(0.0, self.area.h - initial.h);
            }
            Some(Drag::Resize { initial, x, y }) => {
                let (left, right) = resize_axis(initial.x, initial.right(), point.x, *x);
                let (top, bottom) = resize_axis(initial.y, initial.bottom(), point.y, *y);
                self.selection = Rect {
                    x: left,
                    y: top,
                    w: right - left,
                    h: bottom - top,
                };
            }
            Some(Drag::Mark(mark)) => mark.update(self.selection.clamp(point)),
            None => {}
        }
    }

    pub fn finish(&mut self, point: Point) {
        self.update(point);
        if let Some(Drag::Mark(mark)) = self.drag.take()
            && mark.visible()
        {
            self.commit(vec![mark]);
        }
    }

    pub fn insert_text(&mut self, point: Point, text: String) {
        if self.selection.contains(point) && !text.trim().is_empty() {
            let mut mark = Mark::new(self.tool, point, self.color, (self.width * 5.0).max(15.0));
            mark.text = text;
            self.commit(vec![mark]);
        }
    }
}

fn edge(value: f64, first: f64, last: f64) -> i8 {
    if (value - first).abs() <= 6.0 {
        -1
    } else if (value - last).abs() <= 6.0 {
        1
    } else {
        0
    }
}

fn resize_axis(first: f64, last: f64, value: f64, edge: i8) -> (f64, f64) {
    match edge {
        -1 => (value.min(last), value.max(last)),
        1 => (value.min(first), value.max(first)),
        _ => (first, last),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn annotates_clipped_selection_and_undoes_by_group() {
        let mut editor = Editor::new(200.0, 120.0);
        editor.start(Point { x: 25.0, y: 10.0 });
        editor.finish(Point { x: 160.0, y: 100.0 });
        editor.tool = Tool::Arrow;
        editor.start(Point { x: 30.0, y: 20.0 });
        editor.finish(Point { x: 250.0, y: 80.0 });
        assert_eq!(editor.groups[0][0].points[1].x, 160.0);
        editor.undo();
        assert!(editor.groups.is_empty());
        editor.redo();
        assert_eq!(editor.groups.len(), 1);
    }
}
