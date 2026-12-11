//! Photos handed to the Margin window from outside: the Lightroom plugin,
//! Finder's "Open With", or photo paths on the command line.
//!
//! Paths wait in a queue until the window takes them, so a hand-over that
//! arrives while Margin is still starting is not lost. The window is told
//! with an event and then drains the queue itself.

use std::ffi::OsStr;
use std::path::Path;
use std::sync::Mutex;

use tauri::{AppHandle, Emitter, Manager, State};

pub const EVENT: &str = "external-import";
const EXTENSIONS: [&str; 5] = ["jpg", "jpeg", "png", "heic", "heif"];

#[derive(Default)]
pub struct ExternalImports(Mutex<Vec<String>>);

impl ExternalImports {
    fn push(&self, paths: Vec<String>) {
        let mut queue = self.0.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        for path in paths {
            if !queue.contains(&path) {
                queue.push(path);
            }
        }
    }

    fn take(&self) -> Vec<String> {
        std::mem::take(&mut *self.0.lock().unwrap_or_else(|poisoned| poisoned.into_inner()))
    }
}

/// Keep the arguments that name an existing photo by absolute path.
/// Flags, the program's own path and anything Margin cannot import are dropped.
pub fn photo_paths<I, S>(arguments: I) -> Vec<String>
where
    I: IntoIterator<Item = S>,
    S: AsRef<OsStr>,
{
    arguments
        .into_iter()
        .filter_map(|argument| {
            let path = Path::new(argument.as_ref());
            if !path.is_absolute() {
                return None;
            }
            let extension = path.extension()?.to_str()?.to_ascii_lowercase();
            if !EXTENSIONS.contains(&extension.as_str()) || !path.is_file() {
                return None;
            }
            path.to_str().map(str::to_owned)
        })
        .collect()
}

/// Queue photos for the window, tell it, and bring it forward.
pub fn hand_over(app: &AppHandle, paths: Vec<String>) {
    if paths.is_empty() {
        return;
    }
    app.state::<ExternalImports>().push(paths);
    let _ = app.emit_to("main", EVENT, ());
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
    }
}

#[tauri::command]
pub fn take_external_imports(state: State<'_, ExternalImports>) -> Vec<String> {
    state.take()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_only_existing_absolute_photos() {
        let folder = tempfile::tempdir().unwrap();
        let photo = folder.path().join("来自 Lightroom 01.JPG");
        let heic = folder.path().join("b.heic");
        let text = folder.path().join("notes.txt");
        for file in [&photo, &heic, &text] {
            std::fs::write(file, b"x").unwrap();
        }
        let missing = folder.path().join("missing.jpg");
        let arguments = vec![
            "/Applications/Margin.app/Contents/MacOS/liubai".to_owned(),
            "--lightroom".to_owned(),
            "relative.jpg".to_owned(),
            photo.to_str().unwrap().to_owned(),
            heic.to_str().unwrap().to_owned(),
            text.to_str().unwrap().to_owned(),
            missing.to_str().unwrap().to_owned(),
            folder.path().to_str().unwrap().to_owned(),
        ];
        assert_eq!(
            photo_paths(arguments),
            vec![photo.to_str().unwrap().to_owned(), heic.to_str().unwrap().to_owned()]
        );
    }

    #[test]
    fn queue_drops_duplicates_and_empties_on_take() {
        let queue = ExternalImports::default();
        queue.push(vec!["/a.jpg".into(), "/b.jpg".into()]);
        queue.push(vec!["/a.jpg".into(), "/c.jpg".into()]);
        assert_eq!(queue.take(), vec!["/a.jpg", "/b.jpg", "/c.jpg"]);
        assert!(queue.take().is_empty());
    }
}
