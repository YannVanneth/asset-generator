use std::collections::{BTreeMap, HashMap, HashSet};

const DART_KEYWORDS: &[&str] = &[
    "abstract",
    "as",
    "assert",
    "async",
    "await",
    "base",
    "break",
    "case",
    "catch",
    "class",
    "const",
    "continue",
    "covariant",
    "default",
    "deferred",
    "do",
    "dynamic",
    "else",
    "enum",
    "export",
    "extends",
    "extension",
    "external",
    "factory",
    "false",
    "final",
    "finally",
    "for",
    "function",
    "get",
    "hide",
    "if",
    "implements",
    "import",
    "in",
    "interface",
    "is",
    "late",
    "library",
    "mixin",
    "new",
    "null",
    "on",
    "operator",
    "part",
    "required",
    "rethrow",
    "return",
    "sealed",
    "set",
    "show",
    "static",
    "super",
    "switch",
    "sync",
    "this",
    "throw",
    "true",
    "try",
    "type",
    "typedef",
    "var",
    "void",
    "when",
    "while",
    "with",
    "yield",
];

pub fn sanitize_identifier(input: &str) -> String {
    if input.is_empty() {
        return "_".to_string();
    }

    let base_name = if let Some(last_dot) = input.rfind('.') {
        if last_dot > 0 {
            &input[..last_dot]
        } else {
            input
        }
    } else {
        input
    };

    let parts: Vec<&str> = base_name
        .split(|c: char| !c.is_ascii_alphanumeric())
        .filter(|s| !s.is_empty())
        .collect();

    if parts.is_empty() {
        return "_asset".to_string();
    }

    let first = parts[0].to_ascii_lowercase();
    let rest: String = parts[1..].iter().map(|p| capitalize(p)).collect();

    let mut name = format!("{first}{rest}");

    if name.starts_with(|c: char| c.is_ascii_digit()) {
        name = format!("_{name}");
    }

    if DART_KEYWORDS.contains(&name.as_str()) {
        name = format!("{name}Asset");
    }

    name
}

pub fn capitalize(s: &str) -> String {
    let mut chars = s.chars();
    match chars.next() {
        None => String::new(),
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
    }
}

fn class_name_for(folder: &str, path_segments: &[&str]) -> String {
    let mut parts = vec![capitalize(&sanitize_identifier(folder))];
    for segment in path_segments {
        parts.push(capitalize(&sanitize_identifier(segment)));
    }
    format!("_{}", parts.concat())
}

/// Member generated on every helper class that lists all of its asset paths.
const VALUES_MEMBER: &str = "values";

const INHERITED_MEMBERS: &[&str] = &["hashCode", "runtimeType", "toString", "noSuchMethod"];

#[derive(Default)]
struct AssetNode {
    files: Vec<AssetFile>,
    children: BTreeMap<String, AssetNode>,
}

impl AssetNode {
    fn is_empty(&self) -> bool {
        self.files.is_empty() && self.children.is_empty()
    }

    fn collect_paths(&self, out: &mut Vec<String>) {
        for file in &self.files {
            out.push(file.asset_path.clone());
        }
        for child in self.children.values() {
            child.collect_paths(out);
        }
    }
}

struct AssetFile {
    asset_path: String,
    relative_path: String,
    file_name: String,
}

/// Validates and normalizes a configured folder relative to `assets/`.
///
/// Mirrors `_normalizeFolder` in the Dart generator, including its messages.
pub fn normalize_folder(folder: &str) -> Result<String, String> {
    let portable = folder.replace('\\', "/");
    let invalid = || {
        format!(
            "Invalid asset folder '{folder}'. \
             Use a relative folder under assets/ without traversal or glob patterns."
        )
    };
    let bytes = portable.as_bytes();
    let has_drive = bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':';
    if portable.is_empty()
        || portable.starts_with('/')
        || has_drive
        || portable.split('/').any(|s| s == "." || s == "..")
        || portable.contains(['*', '?', '[', ']', '{', '}'])
    {
        return Err(invalid());
    }
    let normalized = portable
        .split('/')
        .filter(|s| !s.is_empty())
        .collect::<Vec<_>>()
        .join("/");
    if normalized.is_empty() {
        return Err(format!("Invalid asset folder '{folder}'."));
    }
    Ok(normalized)
}

/// Whether `name` is a Flutter resolution-variant directory such as `2.0x`.
fn is_resolution_variant(name: &str) -> bool {
    let Some(number) = name.strip_suffix('x') else {
        return false;
    };
    let mut parts = number.splitn(2, '.');
    let whole = parts.next().unwrap_or("");
    let is_digits = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
    is_digits(whole) && parts.all(is_digits)
}

/// Drops a resolution-variant directory directly above the file, if any.
fn fold_resolution_variant<'a>(segments: &[&'a str]) -> Vec<&'a str> {
    let n = segments.len();
    if n >= 2 && is_resolution_variant(segments[n - 2]) {
        let mut folded = segments[..n - 2].to_vec();
        folded.push(segments[n - 1]);
        folded
    } else {
        segments.to_vec()
    }
}

/// The path Flutter uses to load `path`, mirroring `baseAssetPath` in Dart.
pub fn base_asset_path(path: &str) -> String {
    let segments: Vec<&str> = path.split('/').collect();
    fold_resolution_variant(&segments).join("/")
}

/// Whether every segment of `path` is non-empty and not hidden.
pub fn is_visible_asset(path: &str) -> bool {
    !path.is_empty()
        && path
            .replace('\\', "/")
            .split('/')
            .all(|s| !s.is_empty() && !s.starts_with('.'))
}

fn validate_class_name(name: &str) -> Result<(), String> {
    let mut chars = name.chars();
    let valid = match chars.next() {
        Some(c) if c.is_ascii_alphabetic() || c == '_' => {
            chars.all(|c| c.is_ascii_alphanumeric() || c == '_')
        }
        _ => false,
    };
    if !valid || name == "_" || DART_KEYWORDS.contains(&name) {
        return Err(format!(
            "Invalid className '{name}'. Use a valid Dart class identifier."
        ));
    }
    Ok(())
}

/// Escapes `value` for use inside a single- or double-quoted Dart string.
fn quote(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for c in value.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\'' => out.push_str("\\'"),
            '$' => out.push_str("\\$"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{8}' => out.push_str("\\b"),
            '\u{c}' => out.push_str("\\f"),
            c if (c as u32) < 0x20 || c == '\u{7f}' => {
                out.push_str(&format!("\\u{:04x}", c as u32))
            }
            c => out.push(c),
        }
    }
    out
}

fn collision(name: &str, location: &str, previous: &str, source: &str) -> String {
    format!(
        "Asset identifier collision for '{name}' in {location}: \
         {previous} and {source}. Rename one of the assets or folders."
    )
}

fn validate_member_name(name: &str, source: &str) -> Result<(), String> {
    if INHERITED_MEMBERS.contains(&name) {
        return Err(format!(
            "Asset identifier '{name}' from '{source}' conflicts \
             with an inherited Dart member. Rename the asset or folder."
        ));
    }
    Ok(())
}

pub fn generate_dart_code(
    input_file_name: &str,
    context_class_name: &str,
    folders: &[String],
    assets_by_folder: &HashMap<String, Vec<String>>,
    recursive: bool,
    include_part: bool,
) -> Result<String, String> {
    generate_with_docs(
        input_file_name,
        context_class_name,
        folders,
        assets_by_folder,
        recursive,
        include_part,
        &HashMap::new(),
    )
}

pub fn generate_with_docs(
    input_file_name: &str,
    context_class_name: &str,
    folders: &[String],
    assets_by_folder: &HashMap<String, Vec<String>>,
    recursive: bool,
    include_part: bool,
    docs: &HashMap<String, String>,
) -> Result<String, String> {
    validate_class_name(context_class_name)?;
    let mut normalized_folders: Vec<String> = folders
        .iter()
        .map(|f| normalize_folder(f))
        .collect::<Result<HashSet<_>, _>>()?
        .into_iter()
        .collect();
    normalized_folders.sort();
    if normalized_folders.is_empty() {
        return Err("At least one asset folder is required.".to_string());
    }

    let mut trees: BTreeMap<String, AssetNode> = BTreeMap::new();
    for folder in &normalized_folders {
        let mut root = AssetNode::default();
        let expected_prefix = format!("assets/{folder}/");
        let mut seen_paths = HashSet::new();
        let mut seen_base_paths = HashSet::new();

        for asset_path in assets_by_folder.get(folder).into_iter().flatten() {
            if !is_visible_asset(asset_path) || !seen_paths.insert(asset_path.as_str()) {
                continue;
            }
            if !asset_path.starts_with(&expected_prefix) {
                return Err(format!(
                    "Asset '{asset_path}' is outside configured folder '{folder}'."
                ));
            }
            let segments: Vec<&str> = asset_path[expected_prefix.len()..].split('/').collect();
            if segments
                .iter()
                .any(|s| s.is_empty() || *s == "." || *s == "..")
            {
                return Err(format!("Invalid asset path '{asset_path}'."));
            }
            // Flutter picks `2.0x/logo.png` automatically for `logo.png`, so a
            // resolution variant maps onto its base asset instead of a new group.
            let base_segments = fold_resolution_variant(&segments);
            if !recursive && base_segments.len() != 1 {
                continue;
            }
            let base_path = format!("{expected_prefix}{}", base_segments.join("/"));
            if !seen_base_paths.insert(base_path.clone()) {
                continue;
            }
            insert_asset(&mut root, &base_path, &base_segments);
        }

        if root.is_empty() {
            return Err(format!(
                "No visible assets were found in 'assets/{folder}/'."
            ));
        }
        trees.insert(folder.clone(), root);
    }

    validate_unique_names(&normalized_folders, &trees)?;
    validate_generated_class_names(&normalized_folders, &trees, context_class_name)?;

    let mut output = String::new();
    if include_part {
        output.push_str(&format!("part of '{}';\n\n", quote(input_file_name)));
    }

    output.push_str("class AssetPath {\n  const AssetPath._();\n\n");
    for folder in &normalized_folders {
        output.push_str(&format!(
            "  static String {}(String assetName) => 'assets/{}/$assetName';\n",
            sanitize_identifier(folder),
            quote(folder)
        ));
    }
    output.push_str("}\n\n");

    output.push_str(&format!("abstract class _{context_class_name}Context {{\n"));
    for folder in &normalized_folders {
        let helper_class = class_name_for(folder, &[]);
        let instance_name = sanitize_identifier(folder);
        output.push_str(&format!(
            "  {helper_class} {instance_name} = {helper_class}();\n"
        ));
    }
    output.push_str("}\n\n");

    for folder in &normalized_folders {
        render_node(&mut output, &trees[folder], folder, &[], docs);
    }

    Ok(output)
}

fn insert_asset(root: &mut AssetNode, asset_path: &str, segments: &[&str]) {
    let mut node = root;
    let (file_name, dirs) = segments.split_last().expect("segments are never empty");
    for dir in dirs {
        node = node.children.entry((*dir).to_string()).or_default();
    }
    node.files.push(AssetFile {
        asset_path: asset_path.to_string(),
        relative_path: segments.join("/"),
        file_name: (*file_name).to_string(),
    });
}

fn validate_unique_names(
    folders: &[String],
    trees: &BTreeMap<String, AssetNode>,
) -> Result<(), String> {
    let mut root_names: HashMap<String, &str> = HashMap::new();
    for folder in folders {
        let name = sanitize_identifier(folder);
        validate_member_name(&name, folder)?;
        if let Some(previous) = root_names.insert(name.clone(), folder) {
            if previous != folder {
                return Err(collision(&name, "folders", previous, folder));
            }
        }
        validate_node(&trees[folder], folder, &[])?;
    }
    Ok(())
}

fn record_name(
    names: &mut HashMap<String, String>,
    name: String,
    source: &str,
    folder: &str,
    parent_segments: &[&str],
) -> Result<(), String> {
    validate_member_name(&name, source)?;
    if name == VALUES_MEMBER {
        return Err(format!(
            "Asset identifier '{name}' from '{source}' conflicts with the generated \
             '{VALUES_MEMBER}' list. Rename the asset or folder."
        ));
    }
    if let Some(previous) = names.get(&name) {
        if previous != source {
            let location = format!("'assets/{folder}/{}'", parent_segments.join("/"));
            return Err(collision(&name, &location, previous, source));
        }
    }
    names.insert(name, source.to_string());
    Ok(())
}

fn validate_node(node: &AssetNode, folder: &str, parent_segments: &[&str]) -> Result<(), String> {
    let mut names = HashMap::new();
    for file in &node.files {
        let name = sanitize_identifier(&file.file_name);
        record_name(&mut names, name, &file.asset_path, folder, parent_segments)?;
    }
    for (child_name, child_node) in &node.children {
        let name = sanitize_identifier(child_name);
        record_name(&mut names, name, child_name, folder, parent_segments)?;
        let mut next = parent_segments.to_vec();
        next.push(child_name);
        validate_node(child_node, folder, &next)?;
    }
    Ok(())
}

fn validate_generated_class_names(
    folders: &[String],
    trees: &BTreeMap<String, AssetNode>,
    context_class_name: &str,
) -> Result<(), String> {
    let mut class_names: HashMap<String, String> = HashMap::new();
    class_names.insert("AssetPath".into(), "asset path utility".into());
    class_names.insert(
        format!("_{context_class_name}Context"),
        "generated context".into(),
    );
    for folder in folders {
        record_class_name(
            &mut class_names,
            class_name_for(folder, &[]),
            folder.clone(),
        )?;
        walk_class_names(&trees[folder], folder, &[], &mut class_names)?;
    }
    Ok(())
}

fn walk_class_names(
    node: &AssetNode,
    folder: &str,
    parent_segments: &[&str],
    class_names: &mut HashMap<String, String>,
) -> Result<(), String> {
    for (child_name, child_node) in &node.children {
        let mut path = parent_segments.to_vec();
        path.push(child_name);
        let source = format!("{folder}/{}", path.join("/"));
        record_class_name(class_names, class_name_for(folder, &path), source)?;
        walk_class_names(child_node, folder, &path, class_names)?;
    }
    Ok(())
}

fn record_class_name(
    class_names: &mut HashMap<String, String>,
    class_name: String,
    source: String,
) -> Result<(), String> {
    if let Some(previous) = class_names.get(&class_name) {
        return Err(collision(
            &class_name,
            "generated helper classes",
            previous,
            &source,
        ));
    }
    class_names.insert(class_name, source);
    Ok(())
}

fn render_node(
    output: &mut String,
    node: &AssetNode,
    folder: &str,
    path_segments: &[&str],
    docs: &HashMap<String, String>,
) {
    let class_name = class_name_for(folder, path_segments);
    output.push_str(&format!("class {class_name} {{\n"));

    for child_name in node.children.keys() {
        let mut child_path = path_segments.to_vec();
        child_path.push(child_name);
        let child_class = class_name_for(folder, &child_path);
        let instance = sanitize_identifier(child_name);
        output.push_str(&format!("  {child_class} {instance} = {child_class}();\n"));
    }

    let mut sorted_files: Vec<&AssetFile> = node.files.iter().collect();
    sorted_files.sort_by(|a, b| a.asset_path.cmp(&b.asset_path));
    let method = sanitize_identifier(folder);
    for file in sorted_files {
        if let Some(doc) = docs.get(&file.asset_path) {
            output.push_str(&format!("  /// {doc}\n"));
        }
        output.push_str(&format!(
            "  final String {} = AssetPath.{method}(\"{}\");\n",
            sanitize_identifier(&file.file_name),
            quote(&file.relative_path)
        ));
    }

    let mut paths = Vec::new();
    node.collect_paths(&mut paths);
    paths.sort();
    output.push_str(&format!("  final List<String> {VALUES_MEMBER} = const [\n"));
    for path in &paths {
        output.push_str(&format!("    \"{}\",\n", quote(path)));
    }
    output.push_str("  ];\n}\n\n");

    for (child_name, child_node) in &node.children {
        let mut child_path = path_segments.to_vec();
        child_path.push(child_name);
        render_node(output, child_node, folder, &child_path, docs);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_sanitize_identifier() {
        assert_eq!(sanitize_identifier("logo.png"), "logo");
        assert_eq!(sanitize_identifier("user-profile.svg"), "userProfile");
        assert_eq!(sanitize_identifier("123icon.png"), "_123icon");
        assert_eq!(sanitize_identifier("class.png"), "classAsset");
        assert_eq!(sanitize_identifier("data.sample.json"), "dataSample");
    }

    #[test]
    fn test_nested_code_generation() {
        let mut assets = HashMap::new();
        assets.insert(
            "images".to_string(),
            vec!["assets/images/marketing/logo.png".to_string()],
        );
        let output = generate_dart_code(
            "asset_manager.dart",
            "AssetManager",
            &["images".to_string()],
            &assets,
            true,
            true,
        )
        .expect("Generation failed");

        assert!(output.contains("class _ImagesMarketing {"));
        assert!(output.contains("final String logo = AssetPath.images(\"marketing/logo.png\");"));
    }

    #[test]
    fn test_escapes_and_rejects_like_dart() {
        let mut assets = HashMap::new();
        assets.insert(
            "images".to_string(),
            vec!["assets/images/price$tag.png".to_string()],
        );
        let output = generate_dart_code(
            "a.dart",
            "Assets",
            &["images".to_string()],
            &assets,
            false,
            true,
        )
        .unwrap();
        assert!(output.contains(r#"AssetPath.images("price\$tag.png")"#));
        assert!(output.contains(r#""assets/images/price\$tag.png","#));

        assets.insert(
            "images".to_string(),
            vec!["assets/images/to_string.png".to_string()],
        );
        let err = generate_dart_code(
            "a.dart",
            "Assets",
            &["images".to_string()],
            &assets,
            false,
            true,
        )
        .unwrap_err();
        assert!(err.contains("inherited Dart member"));

        assert!(normalize_folder("../images").is_err());
        assert!(normalize_folder("images/*").is_err());
        assert_eq!(normalize_folder("images//icons/").unwrap(), "images/icons");
        assert!(validate_class_name("class").is_err());
    }

    #[test]
    fn test_resolution_variants_fold_into_base_asset() {
        assert_eq!(
            base_asset_path("assets/images/2.0x/logo.png"),
            "assets/images/logo.png"
        );
        assert_eq!(
            base_asset_path("assets/images/3x/logo.png"),
            "assets/images/logo.png"
        );
        assert_eq!(
            base_asset_path("assets/images/v2.0/logo.png"),
            "assets/images/v2.0/logo.png"
        );
        assert_eq!(
            base_asset_path("assets/images/2.0/logo.png"),
            "assets/images/2.0/logo.png"
        );
        assert_eq!(
            base_asset_path("assets/images/.5x/logo.png"),
            "assets/images/.5x/logo.png"
        );

        let mut assets = HashMap::new();
        assets.insert(
            "images".to_string(),
            vec![
                "assets/images/2.0x/logo.png".to_string(),
                "assets/images/3.0x/logo.png".to_string(),
                "assets/images/logo.png".to_string(),
            ],
        );
        let output = generate_dart_code(
            "a.dart",
            "Assets",
            &["images".to_string()],
            &assets,
            true,
            true,
        )
        .unwrap();
        assert!(!output.contains("_Images_2"));
        assert_eq!(output.matches("final String logo").count(), 1);
        assert_eq!(output.matches("\"assets/images/logo.png\",").count(), 1);
    }
}
