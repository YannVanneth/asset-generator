use std::path::Path;
use walkdir::WalkDir;

pub struct ScannedFolder {
    pub folder: String,
    pub asset_paths: Vec<String>,
}

pub fn scan_assets<P: AsRef<Path>>(
    project_root: P,
    folder: &str,
    recursive: bool,
) -> Result<Vec<String>, String> {
    let normalized_folder = crate::generator::normalize_folder(folder)?;
    let asset_dir = project_root
        .as_ref()
        .join("assets")
        .join(&normalized_folder);

    if !asset_dir.exists() {
        return Err(format!(
            "No visible assets were found in 'assets/{}/'.",
            normalized_folder
        ));
    }

    let mut paths = Vec::new();

    let max_depth = if recursive { usize::MAX } else { 1 };
    // Skip hidden entries below the folder root, so files inside hidden
    // directories such as `.git/` are never scanned.
    let walker = WalkDir::new(&asset_dir)
        .max_depth(max_depth)
        .into_iter()
        .filter_entry(|e| e.depth() == 0 || !e.file_name().to_string_lossy().starts_with('.'));

    for entry in walker {
        let entry = match entry {
            Ok(e) => e,
            Err(err) => return Err(format!("Error reading directory: {err}")),
        };

        let file_name = entry.file_name().to_string_lossy();
        if file_name.starts_with('.') {
            continue;
        }

        if entry.file_type().is_file() {
            let relative = match entry.path().strip_prefix(project_root.as_ref()) {
                Ok(rel) => rel,
                Err(_) => continue,
            };

            let path_str = relative.to_string_lossy().replace('\\', "/");
            paths.push(path_str);
        }
    }

    paths.sort();

    if paths.is_empty() {
        return Err(format!(
            "No visible assets were found in 'assets/{}/'.",
            normalized_folder
        ));
    }

    Ok(paths)
}
