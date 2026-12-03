//! Headless entry for the Lightroom Classic plugin in `lightroom/Margin.lrplugin`.
//!
//! Lightroom runs `<Margin executable> --lightroom <request file> <response file>`.
//! Both files are UTF-8 text with one `key=value` per line, so the Lua side needs
//! no JSON library. Rendering reuses the app's own export path and the frame
//! templates saved in the app, read-only: this entry never writes the app's
//! settings, catalog or history, and works while the app is closed.
//!
//! Framed photos are written only below the output folder chosen in Lightroom,
//! sorted by capture date or by export batch, so they never land next to the
//! RAW originals. Existing files are never replaced.

use crate::app_models::StoredState;
use crate::model::{RenderSettings, WatermarkSettings};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};

pub const FLAG: &str = "--lightroom";
const IDENTIFIER: &str = "com.fishyj.liubai";
const MAX_REQUEST_BYTES: u64 = 1024 * 1024;
const MAX_INPUTS: usize = 2000;
const UNKNOWN_DATE_FOLDER: &str = "未知日期";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    Templates,
    Preview,
    Render,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Organize {
    Date,
    Batch,
    Flat,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Input {
    pub path: PathBuf,
    /// Capture date supplied by Lightroom as YYYY-MM-DD, when it has one.
    pub date: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Request {
    pub command: Command,
    pub template: String,
    pub keep_watermark: bool,
    pub output: Option<PathBuf>,
    pub organize: Organize,
    pub batch: Option<String>,
    pub preview_output: Option<PathBuf>,
    pub data_dir: Option<PathBuf>,
    pub inputs: Vec<Input>,
}

/// Run the Lightroom entry when the process was started with `--lightroom`.
pub fn entry_if_requested() -> bool {
    let arguments: Vec<std::ffi::OsString> = std::env::args_os().skip(1).collect();
    if arguments.first().map(|a| a.as_os_str()) != Some(std::ffi::OsStr::new(FLAG)) {
        return false;
    }
    if arguments.len() != 3 {
        eprintln!("Usage: Margin --lightroom <request file> <response file>");
        std::process::exit(2);
    }
    let request_path = PathBuf::from(&arguments[1]);
    let response_path = PathBuf::from(&arguments[2]);
    let lines = match fs::metadata(&request_path)
        .map_err(|e| format!("无法读取 Lightroom 请求：{e}"))
        .and_then(|m| {
            if m.len() > MAX_REQUEST_BYTES {
                Err("Lightroom 请求过大".into())
            } else {
                fs::read_to_string(&request_path).map_err(|e| format!("无法读取 Lightroom 请求：{e}"))
            }
        })
        .and_then(|text| parse_request(&text))
        .map(|request| run(&request))
    {
        Ok(lines) => lines,
        Err(message) => vec![("status".into(), "error".into()), ("message".into(), message)],
    };
    if let Err(error) = write_response(&response_path, &lines) {
        eprintln!("{error}");
        std::process::exit(2);
    }
    true
}

pub fn parse_request(text: &str) -> Result<Request, String> {
    let mut request = Request {
        command: Command::Render,
        template: "current".into(),
        keep_watermark: true,
        output: None,
        organize: Organize::Date,
        batch: None,
        preview_output: None,
        data_dir: None,
        inputs: Vec::new(),
    };
    let mut command = None;
    for raw in text.trim_start_matches('\u{feff}').lines() {
        let line = raw.trim_end_matches('\r');
        if line.trim().is_empty() || line.starts_with('#') {
            continue;
        }
        let (key, value) = line
            .split_once('=')
            .ok_or_else(|| format!("无法理解的请求行：{line}"))?;
        match key {
            "command" => {
                command = Some(match value {
                    "templates" => Command::Templates,
                    "preview" => Command::Preview,
                    "render" => Command::Render,
                    _ => return Err(format!("不支持的命令：{value}")),
                })
            }
            "template" if !value.is_empty() && value.len() <= 300 => request.template = value.into(),
            "watermark" => {
                request.keep_watermark = match value {
                    "keep" => true,
                    "none" => false,
                    _ => return Err(format!("水印选项只能是 keep 或 none：{value}")),
                }
            }
            "output" => request.output = Some(absolute(value, "输出文件夹")?),
            "organize" => {
                request.organize = match value {
                    "date" => Organize::Date,
                    "batch" => Organize::Batch,
                    "flat" => Organize::Flat,
                    _ => return Err(format!("分类方式只能是 date、batch 或 flat：{value}")),
                }
            }
            "batch" => request.batch = Some(value.into()),
            "preview_output" => request.preview_output = Some(absolute(value, "预览文件")?),
            "data_dir" => request.data_dir = Some(absolute(value, "Margin 数据目录")?),
            "input" => {
                if request.inputs.len() >= MAX_INPUTS {
                    return Err(format!("一次最多处理 {MAX_INPUTS} 张照片"));
                }
                let (path, date) = match value.split_once('\t') {
                    Some((path, date)) => (path, valid_date(date)),
                    None => (value, None),
                };
                request.inputs.push(Input {
                    path: absolute(path, "照片")?,
                    date,
                });
            }
            _ => return Err(format!("不支持的请求项：{key}")),
        }
    }
    request.command = command.ok_or("请求缺少 command")?;
    match request.command {
        Command::Templates => {}
        Command::Preview => {
            if request.inputs.len() != 1 {
                return Err("预览需要且只需要一张照片".into());
            }
            if request.preview_output.is_none() {
                return Err("预览缺少 preview_output".into());
            }
        }
        Command::Render => {
            if request.inputs.is_empty() {
                return Err("没有需要加框的照片".into());
            }
            if request.output.is_none() {
                return Err("请选择加框照片的输出文件夹".into());
            }
        }
    }
    Ok(request)
}

fn absolute(value: &str, what: &str) -> Result<PathBuf, String> {
    let path = PathBuf::from(value);
    if value.is_empty() || !path.is_absolute() {
        return Err(format!("{what}需要完整路径：{value}"));
    }
    if path.components().any(|c| matches!(c, std::path::Component::ParentDir)) {
        return Err(format!("{what}路径不能包含 ..：{value}"));
    }
    Ok(path)
}

fn valid_date(value: &str) -> Option<String> {
    let value = value.trim();
    let bytes = value.as_bytes();
    let ok = bytes.len() == 10
        && bytes[4] == b'-'
        && bytes[7] == b'-'
        && bytes
            .iter()
            .enumerate()
            .all(|(i, b)| i == 4 || i == 7 || b.is_ascii_digit());
    ok.then(|| value.to_string())
}

pub fn run(request: &Request) -> Vec<(String, String)> {
    let mut lines = Vec::new();
    let state = match load_state(request.data_dir.as_deref()) {
        Ok(state) => state,
        Err(message) => return error(message),
    };
    match request.command {
        Command::Templates => {
            lines.push(("status".into(), "ok".into()));
            for (id, name, english, category) in template_list(&state) {
                lines.push(("template".into(), format!("{id}\t{name}\t{english}\t{category}")));
            }
        }
        Command::Preview => {
            let settings = match resolve_settings(&state, &request.template, request.keep_watermark) {
                Ok(settings) => settings,
                Err(message) => return error(message),
            };
            let input = &request.inputs[0];
            let destination = request.preview_output.as_ref().unwrap();
            match crate::imaging::export_image(&input.path, &settings, destination) {
                Ok((width, height)) => {
                    lines.push(("status".into(), "ok".into()));
                    lines.push((
                        "preview".into(),
                        format!("{}\t{width}\t{height}", destination.display()),
                    ));
                }
                Err(message) => return error(message),
            }
        }
        Command::Render => {
            let settings = match resolve_settings(&state, &request.template, request.keep_watermark) {
                Ok(settings) => settings,
                Err(message) => return error(message),
            };
            lines.push(("status".into(), "ok".into()));
            let root = request.output.as_ref().unwrap();
            for input in &request.inputs {
                match render_one(input, &settings, root, request) {
                    Ok(path) => lines.push((
                        "output".into(),
                        format!("{}\t{}", input.path.display(), path.display()),
                    )),
                    Err(message) => lines.push((
                        "failed".into(),
                        format!("{}\t{}", input.path.display(), one_line(&message)),
                    )),
                }
            }
        }
    }
    lines
}

fn error(message: String) -> Vec<(String, String)> {
    vec![("status".into(), "error".into()), ("message".into(), message)]
}

fn one_line(text: &str) -> String {
    text.replace(['\n', '\r', '\t'], " ")
}

/// The app's data directory, matching Tauri's `app_data_dir` for this identifier.
pub fn default_data_dir() -> Option<PathBuf> {
    #[cfg(target_os = "macos")]
    {
        std::env::var_os("HOME").map(|home| {
            PathBuf::from(home)
                .join("Library/Application Support")
                .join(IDENTIFIER)
        })
    }
    #[cfg(windows)]
    {
        std::env::var_os("APPDATA").map(|data| PathBuf::from(data).join(IDENTIFIER))
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    {
        std::env::var_os("XDG_DATA_HOME")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/share")))
            .map(|base| base.join(IDENTIFIER))
    }
}

/// Read the app's saved settings and templates without changing them. A missing
/// file means Margin has not been opened yet; defaults are used.
pub fn load_state(data_dir: Option<&Path>) -> Result<StoredState, String> {
    let directory = match data_dir {
        Some(directory) => directory.to_path_buf(),
        None => match default_data_dir() {
            Some(directory) => directory,
            None => return Ok(StoredState::default()),
        },
    };
    for name in ["state.json", "state.backup.json"] {
        let path = directory.join(name);
        if !path.is_file() {
            continue;
        }
        let parsed = fs::File::open(&path)
            .map_err(|e| e.to_string())
            .and_then(|file| serde_json::from_reader::<_, StoredState>(file).map_err(|e| e.to_string()));
        if let Ok(state) = parsed {
            if state.schema_version == 1 {
                return Ok(state);
            }
        }
    }
    if directory.join("state.json").exists() {
        return Err("无法读取 Margin 的设置，请先打开一次 Margin 再试。".into());
    }
    Ok(StoredState::default())
}

pub fn template_list(state: &StoredState) -> Vec<(String, String, String, String)> {
    let mut list = vec![(
        "current".to_string(),
        "Margin 当前设置".to_string(),
        "Current Margin settings".to_string(),
        "current".to_string(),
    )];
    for template in &state.frame_templates {
        list.push((
            format!("saved:{}", template.id),
            one_line(&template.name),
            one_line(&template.name),
            "saved".into(),
        ));
    }
    for (id, name, english, category) in crate::designs::catalog() {
        list.push((
            format!("builtin:{id}"),
            name.into(),
            english.into(),
            category.into(),
        ));
    }
    list
}

/// The app's current settings with the chosen template's frame style applied,
/// exactly as "apply template" does in the app: watermark and export settings
/// are kept unless the watermark is switched off for this export.
pub fn resolve_settings(
    state: &StoredState,
    template: &str,
    keep_watermark: bool,
) -> Result<RenderSettings, String> {
    let mut settings = state.settings.clone();
    let style = if template == "current" {
        None
    } else if let Some(id) = template.strip_prefix("builtin:") {
        Some(crate::designs::settings(id).ok_or_else(|| format!("找不到内置模板：{id}"))?)
    } else if let Some(id) = template.strip_prefix("saved:") {
        Some(
            state
                .frame_templates
                .iter()
                .find(|t| t.id == id)
                .map(|t| t.settings.clone())
                .ok_or("这个个人模板已在 Margin 中删除，请重新选择模板。")?,
        )
    } else {
        return Err(format!("无法识别的模板：{template}"));
    };
    if let Some(style) = style {
        settings.ratio = style.ratio;
        settings.border_percent = style.border_percent;
        settings.frame_color = style.frame_color;
        settings.decoration = style.decoration;
        settings.artwork = style.artwork;
    }
    if !keep_watermark {
        settings.watermark = WatermarkSettings::default();
    }
    // Lightroom already chose the size and colour space; Margin only adds the frame.
    settings.export.format = "jpg".into();
    settings.export.long_edge = None;
    crate::imaging::validate_settings(&settings)?;
    Ok(settings)
}

pub fn sanitize_folder(label: &str) -> String {
    let cleaned: String = label
        .chars()
        .map(|c| match c {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' => '-',
            c if c.is_control() => ' ',
            c => c,
        })
        .collect();
    let cleaned = cleaned.trim().trim_matches('.').trim().to_string();
    let cleaned: String = cleaned.chars().take(80).collect();
    if cleaned.is_empty() {
        "Lightroom 导出".into()
    } else {
        cleaned
    }
}

/// The folder below the output root for one photo.
pub fn target_folder(root: &Path, input: &Input, organize: Organize, batch: Option<&str>) -> PathBuf {
    match organize {
        Organize::Flat => root.to_path_buf(),
        Organize::Batch => root.join(sanitize_folder(batch.unwrap_or(""))),
        Organize::Date => {
            let date = input.date.clone().or_else(|| {
                crate::imaging::camera_info(&input.path)
                    .ok()
                    .and_then(|info| info.date)
                    .and_then(|d| valid_date(&d.replace('.', "-")))
            });
            root.join(date.unwrap_or_else(|| UNKNOWN_DATE_FOLDER.into()))
        }
    }
}

/// Reserve `<name>-framed.jpg` in `folder`, adding " (2)", " (3)"… instead of
/// replacing a file that already exists.
pub fn reserve_output(folder: &Path, source: &Path) -> Result<PathBuf, String> {
    let stem = source
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "photo".into());
    let stem = sanitize_folder(&stem);
    for n in 1..10_000 {
        let name = if n == 1 {
            format!("{stem}-framed.jpg")
        } else {
            format!("{stem}-framed ({n}).jpg")
        };
        let candidate = folder.join(name);
        match OpenOptions::new().write(true).create_new(true).open(&candidate) {
            Ok(_) => return Ok(candidate),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(format!("无法在输出文件夹中建立文件：{e}")),
        }
    }
    Err("输出文件夹中同名文件过多".into())
}

fn render_one(input: &Input, settings: &RenderSettings, root: &Path, request: &Request) -> Result<PathBuf, String> {
    if !input.path.is_file() {
        return Err("找不到 Lightroom 导出的照片".into());
    }
    let folder = target_folder(root, input, request.organize, request.batch.as_deref());
    fs::create_dir_all(&folder).map_err(|e| format!("无法建立输出文件夹：{e}"))?;
    if same_file(&folder, input.path.parent().unwrap_or(Path::new(""))) {
        return Err("输出文件夹不能和照片所在文件夹相同，请另选一个文件夹。".into());
    }
    let destination = reserve_output(&folder, &input.path)?;
    match crate::imaging::export_image(&input.path, settings, &destination) {
        Ok(_) => Ok(destination),
        Err(message) => {
            let _ = fs::remove_file(&destination);
            Err(message)
        }
    }
}

fn same_file(a: &Path, b: &Path) -> bool {
    match (fs::canonicalize(a), fs::canonicalize(b)) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

pub fn write_response(path: &Path, lines: &[(String, String)]) -> Result<(), String> {
    let mut text = String::new();
    for (key, value) in lines {
        text.push_str(key);
        text.push('=');
        text.push_str(&value.replace(['\n', '\r'], " "));
        text.push('\n');
    }
    let directory = path.parent().ok_or("响应文件路径无效")?;
    let mut temporary = tempfile::NamedTempFile::new_in(directory)
        .map_err(|e| format!("无法写入响应文件：{e}"))?;
    temporary
        .write_all(text.as_bytes())
        .map_err(|e| format!("无法写入响应文件：{e}"))?;
    temporary
        .persist(path)
        .map_err(|e| format!("无法写入响应文件：{}", e.error))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app_models::FrameTemplate;

    fn jpeg(path: &Path, width: u32, height: u32) {
        let image = image::RgbImage::from_fn(width, height, |x, y| {
            image::Rgb([(x * 7 % 255) as u8, (y * 5 % 255) as u8, 120])
        });
        image.save(path).unwrap();
    }

    #[test]
    fn parses_inputs_with_dates_and_ignores_comments() {
        let request = parse_request(
            "\u{feff}# from Lightroom\r\ncommand=render\r\ntemplate=builtin:gallery\noutput=/tmp/out\norganize=batch\nbatch=2026-12-03 14.05\ninput=/tmp/a.jpg\t2026-11-20\ninput=/tmp/b c.jpg\n",
        )
        .unwrap();
        assert_eq!(request.command, Command::Render);
        assert_eq!(request.organize, Organize::Batch);
        assert_eq!(request.inputs.len(), 2);
        assert_eq!(request.inputs[0].date.as_deref(), Some("2026-11-20"));
        assert_eq!(request.inputs[1].path, PathBuf::from("/tmp/b c.jpg"));
        assert_eq!(request.inputs[1].date, None);
    }

    #[test]
    fn rejects_relative_paths_unknown_keys_and_missing_output() {
        assert!(parse_request("command=render\noutput=/tmp/o\ninput=a.jpg\n").is_err());
        assert!(parse_request("command=render\noutput=/tmp/../etc\ninput=/tmp/a.jpg\n").is_err());
        assert!(parse_request("command=render\nsurprise=1\n").is_err());
        assert!(parse_request("command=render\ninput=/tmp/a.jpg\n").is_err());
        assert!(parse_request("command=preview\ninput=/tmp/a.jpg\n").is_err());
        assert!(parse_request("template=current\n").is_err());
    }

    #[test]
    fn invalid_dates_are_dropped_rather_than_used_as_folders() {
        let request = parse_request("command=render\noutput=/tmp/o\ninput=/tmp/a.jpg\t../../x\n").unwrap();
        assert_eq!(request.inputs[0].date, None);
    }

    #[test]
    fn folder_labels_cannot_escape_the_output_root() {
        assert_eq!(sanitize_folder("../2026/12:03"), "-2026-12-03");
        assert_eq!(sanitize_folder("  ..  "), "Lightroom 导出");
        assert_eq!(sanitize_folder("批次\n2026"), "批次 2026");
        let root = Path::new("/out");
        let input = Input { path: "/in/a.jpg".into(), date: None };
        assert_eq!(target_folder(root, &input, Organize::Batch, Some("a/b")), PathBuf::from("/out/a-b"));
        assert_eq!(target_folder(root, &input, Organize::Flat, None), PathBuf::from("/out"));
    }

    #[test]
    fn template_keeps_watermark_and_export_but_replaces_frame_style() {
        let mut state = StoredState::default();
        state.settings.watermark.kind = "text".into();
        state.settings.watermark.text = "FishyJ".into();
        state.settings.export.jpeg_quality = 88;
        state.settings.export.long_edge = Some(1000);
        let builtin = crate::designs::catalog()[0].0;
        let resolved = resolve_settings(&state, &format!("builtin:{builtin}"), true).unwrap();
        let expected = crate::designs::settings(builtin).unwrap();
        assert_eq!(resolved.border_percent, expected.border_percent);
        assert_eq!(resolved.frame_color, expected.frame_color);
        assert_eq!(resolved.watermark.text, "FishyJ");
        assert_eq!(resolved.export.jpeg_quality, 88);
        assert_eq!(resolved.export.long_edge, None);
        let bare = resolve_settings(&state, "current", false).unwrap();
        assert_eq!(bare.watermark.kind, "none");
        assert!(resolve_settings(&state, "saved:missing", true).is_err());
        assert!(resolve_settings(&state, "nonsense", true).is_err());

        let mut saved = RenderSettings::default();
        saved.border_percent = 9.0;
        saved.frame_color = "#101010".into();
        state.frame_templates.push(FrameTemplate {
            id: "t1".into(),
            name: "我的黑框".into(),
            settings: saved,
            thumbnail: String::new(),
        });
        let custom = resolve_settings(&state, "saved:t1", true).unwrap();
        assert_eq!(custom.border_percent, 9.0);
        assert_eq!(custom.frame_color, "#101010");
        assert!(template_list(&state)
            .iter()
            .any(|t| t.0 == "saved:t1" && t.1 == "我的黑框" && t.3 == "saved"));
    }

    #[test]
    fn renders_into_date_and_batch_folders_without_touching_the_source() {
        let temp = tempfile::tempdir().unwrap();
        let source_dir = temp.path().join("lightroom-temp");
        fs::create_dir_all(&source_dir).unwrap();
        let source = source_dir.join("DSC0001.jpg");
        jpeg(&source, 120, 80);
        let original = fs::read(&source).unwrap();
        let data = temp.path().join("data");
        let root = temp.path().join("framed");

        let text = format!(
            "command=render\ntemplate=current\noutput={}\norganize=date\ndata_dir={}\ninput={}\t2026-11-20\ninput={}\t2026-11-20\ninput={}\n",
            root.display(),
            data.display(),
            source.display(),
            source.display(),
            source_dir.join("missing.jpg").display()
        );
        let lines = run(&parse_request(&text).unwrap());
        assert_eq!(lines[0], ("status".into(), "ok".into()));
        let outputs: Vec<_> = lines.iter().filter(|l| l.0 == "output").collect();
        assert_eq!(outputs.len(), 2);
        assert!(root.join("2026-11-20/DSC0001-framed.jpg").is_file());
        assert!(root.join("2026-11-20/DSC0001-framed (2).jpg").is_file());
        assert!(lines.iter().any(|l| l.0 == "failed" && l.1.contains("missing.jpg")));
        assert_eq!(fs::read(&source).unwrap(), original);
        let framed = image::open(root.join("2026-11-20/DSC0001-framed.jpg")).unwrap();
        assert!(framed.width() > 120 && framed.height() > 80);

        let text = format!(
            "command=render\ntemplate=current\noutput={}\norganize=batch\nbatch=2026-12-03 14.05\ndata_dir={}\ninput={}\n",
            root.display(),
            data.display(),
            source.display()
        );
        run(&parse_request(&text).unwrap());
        assert!(root.join("2026-12-03 14.05/DSC0001-framed.jpg").is_file());
    }

    #[test]
    fn refuses_to_write_next_to_the_photo() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("a.jpg");
        jpeg(&source, 60, 40);
        let text = format!(
            "command=render\noutput={}\norganize=flat\ndata_dir={}\ninput={}\n",
            temp.path().display(),
            temp.path().join("data").display(),
            source.display()
        );
        let lines = run(&parse_request(&text).unwrap());
        assert!(lines.iter().any(|l| l.0 == "failed" && l.1.contains("不能和照片所在文件夹相同")));
        assert_eq!(fs::read_dir(temp.path()).unwrap().count(), 1);
    }

    #[test]
    fn preview_and_template_list_round_trip_through_files() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("p.jpg");
        jpeg(&source, 90, 60);
        let preview = temp.path().join("preview.jpg");
        let lines = run(
            &parse_request(&format!(
                "command=preview\ntemplate=builtin:{}\npreview_output={}\ndata_dir={}\ninput={}\n",
                crate::designs::catalog()[0].0,
                preview.display(),
                temp.path().join("data").display(),
                source.display()
            ))
            .unwrap(),
        );
        assert_eq!(lines[0].1, "ok");
        assert!(lines[1].1.starts_with(&preview.display().to_string()));
        assert!(preview.is_file());

        let response = temp.path().join("response.txt");
        let lines = run(&parse_request(&format!("command=templates\ndata_dir={}\n", temp.path().display())).unwrap());
        write_response(&response, &lines).unwrap();
        let text = fs::read_to_string(&response).unwrap();
        assert!(text.starts_with("status=ok\ntemplate=current\t"));
        assert!(text.lines().filter(|l| l.starts_with("template=builtin:")).count() == crate::designs::catalog().len());
    }

    #[test]
    fn unreadable_saved_state_is_reported_instead_of_using_defaults() {
        let temp = tempfile::tempdir().unwrap();
        fs::write(temp.path().join("state.json"), "{broken").unwrap();
        assert!(load_state(Some(temp.path())).is_err());
        fs::write(temp.path().join("state.backup.json"), "{\"schemaVersion\":1}").unwrap();
        assert!(load_state(Some(temp.path())).is_ok());
    }
}
