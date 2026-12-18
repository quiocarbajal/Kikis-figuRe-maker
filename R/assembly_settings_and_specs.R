# Figure assembly toolkit: settings, units, and specification tables
#
# Part of the paper-figure assembly toolkit. All files in this folder are
# loaded together with:
#   for (toolkit_file in list.files(file.path("figure_assembly", "R"), pattern = "\\.R$", full.names = TRUE)) source(toolkit_file)
#
# HARD RULE OF THIS TOOLKIT: it changes appearance only (sizes, fonts, line
# widths, legend placement, fixed point sizes). It never changes data,
# filtering, statistics, scales, axis limits, or aesthetic mappings.

library(tidyverse)
library(xml2)

# ---- Unit conversions --------------------------------------------------------

millimetres_per_inch <- 25.4
millimetres_per_point <- 25.4 / 72 # 1 pt (PostScript point) = 1/72 inch
millimetres_per_css_pixel <- 25.4 / 96 # SVG "px" and unit-less lengths = 1/96 inch

point_to_millimetre <- function(length_pt) length_pt * millimetres_per_point
millimetre_to_point <- function(length_mm) length_mm / millimetres_per_point
millimetre_to_inch <- function(length_mm) length_mm / millimetres_per_inch

# ggplot2 text drawn by layers (geom_text, geom_label) takes size in mm.
font_pt_to_geom_text_size <- function(font_pt) font_pt / ggplot2::.pt

# ggplot2 linewidth: 1 unit = .pt * 1/96 inch (about 0.75 mm, a historical
# ggplot2 convention). Converts a line width in pt to ggplot2 linewidth.
line_pt_to_ggplot_linewidth <- function(line_pt) line_pt * (96 / 72) / ggplot2::.pt

# ---- Specification table columns ---------------------------------------------

# Every column of panel_specs.tsv. Units are part of each column name.
panel_spec_columns <- c(
  "plot_id",               # full knitr chunk label of the plot
  "figure",                # e.g. Figure3, FigureS2
  "panel_letter",          # e.g. a, b (case is set by the journal preset)
  "plot_kind",             # ggplot, pheatmap, euler, upset, external (sets the box's setting names)
  "x_mm", "y_mm",          # top-left corner of the plot on the figure page
  "width_mm", "height_mm", # physical size of the whole plot
  # Text sizes (pt) and styles (plain, bold, italic, bold.italic). Empty cells
  # take the project's common text theme (project_settings.tsv).
  "title_pt", "subtitle_pt", "caption_pt", "axis_title_pt", "axis_text_pt",
  "title_face", "subtitle_face", "caption_face", "axis_title_face", "axis_text_face",
  "x_text_angle",          # rotation of x-axis tick labels in degrees (e.g. 45, 90)
  "legend_title_pt", "legend_text_pt", "legend_title_face", "legend_text_face", "legend_key_mm",
  "strip_text_pt", "strip_text_face",
  "label_text_pt",         # text drawn by layers: geom_text, geom_label, ggrepel
  "label_text_face",
  "axis_line_pt",          # axis lines and ticks (only where the plot draws them)
  "grid_line_pt",          # panel grid lines (only where the plot draws them)
  "line_width_pt",         # lines drawn by layers (geom_line, geom_errorbar, ...)
  "point_size_ggplot",     # geom_point size in ggplot2's own size unit
  "mapped_size_factor",    # multiplies sizes mapped to data (e.g. DotPlot dots); relative sizes kept
  "alpha",                 # fixed transparency of layers (0-1)
  "legend_position",       # none, right, left, top, bottom, inside
  "legend_box_layout",     # vertical or horizontal: how several legends are arranged
  "legend_spacing_mm",     # space between the plot and its legend, and between legends
                           # (also keys to frame, and inset from the panel edge for an
                           # inside legend); empty cells take the common value
                           # (project_settings.tsv)
  "heatmap_font_pt", "heatmap_row_font_pt", "heatmap_col_font_pt",
  "heatmap_cell_border",   # colour name, hex code, or NA for no border
  "euler_label_pt", "euler_quantity_pt", "euler_label_face", "euler_quantity_face",
  "upset_text_scale",     # UpSetR text.scale multiplier
  "title_text", "subtitle_text", "caption_text", # ggplot2 label wording; a typed \n = line break
  "x_title_text", "y_title_text",
  "letter_dx_mm", "letter_dy_mm", # panel-letter offset from the plot corner
  "move_to_annotations",   # elements drawn as editable annotations instead of in the plot:
                           # legend, strip labels, point labels (ggplot); set names (euler)
  "moved_placed",          # written by the canvas build: moved elements already placed once,
                           # never placed again (clear an entry to get a fresh copy)
  "notes"                  # plain-language instructions from the latest canvas; emptied
                           # by the build of the next working round
)

figure_layout_columns <- c("figure", "page_width_mm", "page_height_mm", "notes")

empty_panel_specs <- function() {
  as_tibble(set_names(rep(list(character()), length(panel_spec_columns)), panel_spec_columns))
}

empty_figure_layout <- function() {
  as_tibble(set_names(rep(list(character()), length(figure_layout_columns)), figure_layout_columns))
}

# ---- Reading and writing tables ----------------------------------------------

# All tables are read as text; numbers are converted only where they are used.
read_text_table <- function(table_path) {
  read_tsv(table_path, col_types = cols(.default = col_character()), na = c("", "NA"), progress = FALSE)
}

read_panel_specs <- function(panel_specs_path) {
  if (!file.exists(panel_specs_path)) {
    return(empty_panel_specs())
  }
  panel_specs <- read_text_table(panel_specs_path)
  missing_columns <- setdiff(panel_spec_columns, names(panel_specs))
  for (missing_column in missing_columns) panel_specs[[missing_column]] <- NA_character_
  duplicated_plot_ids <- unique(panel_specs$plot_id[duplicated(panel_specs$plot_id)])
  if (length(duplicated_plot_ids) > 0) {
    stop("panel_specs.tsv lists these plot_id values more than once: ",
         paste(duplicated_plot_ids, collapse = ", "), call. = FALSE)
  }
  panel_specs |> dplyr::select(all_of(panel_spec_columns), everything())
}

read_figure_layout <- function(figure_layout_path) {
  if (!file.exists(figure_layout_path)) {
    return(empty_figure_layout())
  }
  read_text_table(figure_layout_path)
}

write_panel_specs <- function(panel_specs, panel_specs_path) {
  write_tsv(panel_specs, panel_specs_path, na = "")
  invisible(panel_specs_path)
}

write_figure_layout <- function(figure_layout, figure_layout_path) {
  write_tsv(figure_layout, figure_layout_path, na = "")
  invisible(figure_layout_path)
}

# project_settings.tsv has two columns: setting, value.
read_project_settings <- function(project_settings_path) {
  settings_table <- read_text_table(project_settings_path)
  as.list(set_names(settings_table$value, settings_table$setting))
}

read_journal_presets <- function(journal_presets_path) {
  read_text_table(journal_presets_path)
}

select_journal_preset <- function(journal_presets, journal_id) {
  selected_preset <- dplyr::filter(journal_presets, .data$journal_id == .env$journal_id)
  if (nrow(selected_preset) != 1) {
    stop("Journal '", journal_id, "' is not in journal_presets.tsv. Available: ",
         paste(journal_presets$journal_id, collapse = ", "), call. = FALSE)
  }
  as.list(selected_preset)
}

# ---- One line width for every figure -----------------------------------------

# The project's line width in pt: project_settings line_width_pt if set,
# otherwise the journal preset's default_line_pt.
project_line_width_pt <- function(project_settings, journal_preset) {
  project_value <- suppressWarnings(as.numeric(project_settings$line_width_pt))
  if (length(project_value) == 1 && !is.na(project_value)) {
    return(project_value)
  }
  as.numeric(journal_preset$default_line_pt)
}

# Round 0: writes the project line width into axis_line_pt, grid_line_pt and
# line_width_pt of every ggplot2 row that has no value yet, so all figures
# share one line width. Values already in the table (set by the user) are
# kept. Lines a plot does not draw (e.g. no grid) stay absent.
apply_project_line_widths <- function(panel_specs, line_width_pt) {
  is_ggplot_row <- coalesce(na_if(panel_specs$plot_kind, ""), "ggplot") == "ggplot"
  for (column_name in c("axis_line_pt", "grid_line_pt", "line_width_pt")) {
    is_empty <- is.na(panel_specs[[column_name]]) | panel_specs[[column_name]] == ""
    panel_specs[[column_name]][is_ggplot_row & is_empty] <- format(line_width_pt)
  }
  panel_specs
}

# ---- Common text theme -------------------------------------------------------

# One size (pt) and one style per kind of text, for every figure, set in
# project_settings.tsv. At every render, a plot whose own cell in
# panel_specs.tsv is empty gets the common value, so a size or style from the
# plot's code never reaches a figure; a value in the plot's row is an exception
# for that plot. A common setting left empty changes nothing. The space
# between a ggplot2 plot and its legend follows the same rule: ggplot2 sizes it
# from its base font, which the toolkit never changes, so small text would
# otherwise keep an 11 pt plot's 5.8 mm gap.
common_text_settings <- tribble(
  ~common_setting,     ~value_type,
  "title_pt",          "pt",
  "subtitle_pt",       "pt",
  "caption_pt",        "pt",
  "axis_title_pt",     "pt",
  "axis_text_pt",      "pt",
  "legend_title_pt",   "pt",
  "legend_text_pt",    "pt",
  "strip_text_pt",     "pt",
  "label_text_pt",     "pt",
  "title_face",        "face",
  "subtitle_face",     "face",
  "caption_face",      "face",
  "axis_title_face",   "face",
  "axis_text_face",    "face",
  "legend_title_face", "face",
  "legend_text_face",  "face",
  "strip_text_face",   "face",
  "label_text_face",   "face",
  "legend_spacing_mm", "mm"
)

# The panel_specs.tsv columns each common setting fills, per plot kind. Euler
# set names and numbers are text drawn inside a plot, like ggplot2 labels.
# pheatmap's base size sets its legend text (and, as multiples of it, its
# title and cell numbers, which the toolkit does not set).
common_text_columns <- bind_rows(
  tibble(plot_kind = "ggplot", column_name = common_text_settings$common_setting,
         common_setting = common_text_settings$common_setting),
  tribble(
    ~plot_kind,  ~column_name,          ~common_setting,
    "euler",     "title_pt",            "title_pt",
    "euler",     "title_face",          "title_face",
    "euler",     "euler_label_pt",      "label_text_pt",
    "euler",     "euler_label_face",    "label_text_face",
    "euler",     "euler_quantity_pt",   "label_text_pt",
    "euler",     "euler_quantity_face", "label_text_face",
    "pheatmap",  "heatmap_font_pt",     "legend_text_pt",
    "pheatmap",  "heatmap_row_font_pt", "axis_text_pt",
    "pheatmap",  "heatmap_col_font_pt", "axis_text_pt"
  )
)

# The common values set in project_settings.tsv, checked and written the way
# box notes store them (e.g. "bold italic" -> "bold.italic"): a named
# character vector, NA where a setting is empty or missing.
read_common_text_theme <- function(project_settings) {
  common_values <- map_chr(common_text_settings$common_setting, \(setting_name) {
    written_value <- project_settings[[setting_name]]
    if (is.null(written_value) || is.na(written_value) || str_trim(written_value) == "") {
      return(NA_character_)
    }
    value_type <- common_text_settings$value_type[common_text_settings$common_setting == setting_name]
    parsed_value <- parse_setting_value(written_value, value_type)
    if (!is.na(parsed_value$problem)) {
      stop("project_settings.tsv, common text setting ", setting_name, ": ", parsed_value$problem, call. = FALSE)
    }
    parsed_value$value
  })
  set_names(common_values, common_text_settings$common_setting)
}

# Reads the common text theme of a project, or an empty one when the project
# has no project_settings.tsv (e.g. a table checked outside a project).
read_project_common_text_theme <- function(assembly_directory) {
  project_settings_path <- file.path(assembly_directory, "settings", "project_settings.tsv")
  project_settings <- if (file.exists(project_settings_path)) read_project_settings(project_settings_path) else list()
  read_common_text_theme(project_settings)
}

# The common value for one panel_specs.tsv column of a plot kind (NA if none).
common_value_for_column <- function(common_text_theme, plot_kind, column_name) {
  common_setting <- common_text_columns$common_setting[common_text_columns$plot_kind == plot_kind &
                                                         common_text_columns$column_name == column_name]
  if (length(common_setting) == 0) {
    return(NA_character_)
  }
  unname(common_text_theme[[common_setting]])
}

# The table the placeholders draw with: every empty text cell takes the common
# value for its plot kind. Only for drawing; never written to panel_specs.tsv.
apply_common_text_theme <- function(panel_specs, common_text_theme) {
  plot_kinds <- coalesce(na_if(panel_specs$plot_kind, ""), "ggplot")
  for (mapping_index in seq_len(nrow(common_text_columns))) {
    common_value <- common_text_theme[[common_text_columns$common_setting[mapping_index]]]
    if (is.na(common_value)) next
    column_name <- common_text_columns$column_name[mapping_index]
    is_empty <- is.na(panel_specs[[column_name]]) | panel_specs[[column_name]] == ""
    panel_specs[[column_name]][plot_kinds == common_text_columns$plot_kind[mapping_index] & is_empty] <- common_value
  }
  panel_specs
}

# ---- Looking up one value ----------------------------------------------------

# Returns the value of `field_name` for `plot_id`, or `default` when the table
# has no row for the plot or the cell is empty. The type follows `default`:
# numeric default -> numeric value; otherwise text.
lookup_panel_spec <- function(panel_specs, plot_id, field_name, default) {
  if (is.null(plot_id) || !field_name %in% names(panel_specs)) {
    return(default)
  }
  matching_values <- panel_specs[[field_name]][panel_specs$plot_id == plot_id]
  if (length(matching_values) == 0 || is.na(matching_values[[1]]) || matching_values[[1]] == "") {
    return(default)
  }
  spec_value <- matching_values[[1]]
  if (is.numeric(default)) {
    numeric_value <- suppressWarnings(as.numeric(spec_value))
    if (is.na(numeric_value)) {
      stop("panel_specs.tsv: '", field_name, "' for '", plot_id, "' must be a number, found '",
           spec_value, "'.", call. = FALSE)
    }
    return(numeric_value)
  }
  if (identical(spec_value, "NA")) NA else spec_value
}

# ---- Which figure a plot belongs to ------------------------------------------

# Figure name from the panel_specs "figure" column, otherwise from the chunk
# label using the project's figure_label_pattern (first capture group is the
# figure number, e.g. "fig-3a-umap" -> "3" -> "Figure3"; "fig-s2b" -> "FigureS2").
# Returns NA when the plot is not part of any figure.
figure_for_plot <- function(plot_id, panel_specs, figure_label_pattern) {
  figure_from_table <- lookup_panel_spec(panel_specs, plot_id, "figure", default = NA_character_)
  if (!is.na(figure_from_table)) {
    return(figure_from_table)
  }
  if (is.null(figure_label_pattern) || is.na(figure_label_pattern) || figure_label_pattern == "") {
    return(NA_character_)
  }
  figure_number <- str_match(plot_id, regex(figure_label_pattern, ignore_case = TRUE))[, 2]
  if (is.na(figure_number)) NA_character_ else paste0("Figure", toupper(figure_number))
}
