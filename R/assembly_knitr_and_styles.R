# Figure assembly toolkit: knitr integration and appearance placeholders
#
# start_figure_assembly() is called once at the top of the figures document.
# It returns the placeholder functions used in the plotting chunks:
#   ggplot2 plots: + figure_style()            (one placeholder, last line)
#   pheatmap:      figure_pheatmap(...)         (instead of pheatmap(...))
#   eulerr:        figure_euler_plot(fit, ...)  (instead of plot(fit, ...))
#   UpSetR:        figure_upset(...)            (instead of upset(...))
#   several plots combined into one panel: figure_combine({ ... }) around the
#                  chunk's code (the plots keep their own placeholders)
#   shared headers drawn by a combining chunk: sizes from figure_header_style()
# Plot size and output folder need no placeholder: they come from
# panel_specs.tsv, found by the chunk label.
#
# During a render, every figure plot is drawn twice:
# - The report copy: drawn by knitr exactly as the chunk is written, with the
#   report's own size, device and display settings. Only this copy is shown
#   in the report.
# - The assembly copy: the plot at its panel size (width_mm x height_mm),
#   restyled from panel_specs.tsv, saved as
#   drafting/<Figure>/plots/<plot_id>-<n>.svg (final_plots/ in a final render).
#   Placeholders draw it themselves from the restyled plot. In figure chunks
#   without a placeholder, a printed plot object (ggplot, Euler, UpSet) is
#   drawn into it directly, and any other plot (e.g. base R graphics) by a
#   second knitr device that redraws knitr's recording of the plot at the
#   panel size (make_assembly_copy_device()).
#
# Every placeholder changes only settings from a fixed, permitted list of
# appearance settings. Without a table entry or a common text setting
# (project_settings.tsv), a placeholder changes nothing.
# Outside a render (chunks run by hand), placeholders change nothing either:
# table settings are chosen for the figure's width_mm x height_mm, which only
# a render uses, so the plot is shown as its own code draws it.

# Label of the chunk being rendered (NULL outside knitr).
current_chunk_label <- function() {
  if (!requireNamespace("knitr", quietly = TRUE)) {
    return(NULL)
  }
  knitr::opts_current$get("label")
}

# TRUE while knitr renders a document; FALSE when chunks are run by hand.
is_rendering <- function() {
  isTRUE(getOption("knitr.in.progress"))
}

# Said once per R session, the first time a placeholder runs outside a render.
note_drawn_as_written <- function() {
  if (isTRUE(getOption("figure_assembly.drawn_as_written_noted"))) {
    return(invisible(FALSE))
  }
  options(figure_assembly.drawn_as_written_noted = TRUE)
  message("Figure assembly: outside a render, plots are drawn as written; ",
          "panel_specs.tsv settings and sizes apply only when the document is rendered.")
  invisible(TRUE)
}

# ---- Theme part of figure_style() --------------------------------------------

# Theme elements each setting applies to. Specific elements (x/y, sides) are
# included because a plot's own theme may set them directly, and a specific
# element always wins over its general parent in ggplot2.
axis_sides <- function(prefix) {
  c(prefix, paste0(prefix, c(".x", ".y", ".x.top", ".x.bottom", ".y.left", ".y.right")))
}
theme_text_elements <- list(
  title_pt = "plot.title", subtitle_pt = "plot.subtitle", caption_pt = "plot.caption",
  axis_title_pt = axis_sides("axis.title"), axis_text_pt = axis_sides("axis.text"),
  legend_title_pt = "legend.title", legend_text_pt = "legend.text",
  strip_text_pt = c("strip.text", "strip.text.x", "strip.text.y", "strip.text.x.top", "strip.text.x.bottom",
                    "strip.text.y.left", "strip.text.y.right")
)
theme_line_elements <- list(
  # Colour-bar ticks are axis-like lines too: one width for all of them.
  axis_line_pt = c(axis_sides("axis.line"), axis_sides("axis.ticks"), "legend.ticks"),
  grid_line_pt = c("panel.grid", "panel.grid.major", "panel.grid.minor", "panel.grid.major.x",
                   "panel.grid.major.y", "panel.grid.minor.x", "panel.grid.minor.y")
)

# TRUE when the element is drawn in this plot (not switched off with
# element_blank). Settings are only applied to drawn elements, so a table value
# can never make hidden text or lines appear.
element_is_drawn <- function(complete_plot_theme, element_name) {
  element <- tryCatch(calc_element(element_name, complete_plot_theme), error = \(error) NULL)
  !is.null(element) && !is_theme_element(element, "blank")
}

# TRUE when the plot's legend has a visible frame: an outline, or a fill that
# differs from the plot's background. ggplot2's default themes fill legends
# white on a white plot, which is not a frame.
legend_has_frame <- function(complete_plot_theme) {
  if (!element_is_drawn(complete_plot_theme, "legend.background")) {
    return(FALSE)
  }
  legend_background <- calc_element("legend.background", complete_plot_theme)
  is_visible_colour <- function(colour) {
    !is.null(colour) && !is.na(colour) && grDevices::col2rgb(colour, alpha = TRUE)[4] > 0
  }
  has_outline <- is_visible_colour(legend_background$colour) && coalesce(legend_background$linewidth, 1) > 0
  plot_background_fill <- if (element_is_drawn(complete_plot_theme, "plot.background")) {
    calc_element("plot.background", complete_plot_theme)$fill
  }
  colour_rgba <- function(colour) as.vector(grDevices::col2rgb(colour, alpha = TRUE))
  plot_fill_rgba <- if (is_visible_colour(plot_background_fill)) colour_rgba(plot_background_fill)
  has_own_fill <- is_visible_colour(legend_background$fill) &&
    !identical(colour_rgba(legend_background$fill), plot_fill_rgba)
  has_outline || has_own_fill
}

build_appearance_theme <- function(panel_specs, plot_id, font_family, plot) {
  complete_plot_theme <- complete_theme(plot$theme)
  theme_settings <- list()
  # Text properties are collected per element first (size, face, angle), then
  # turned into one element_text each, so settings do not overwrite each other.
  text_properties <- list()
  add_text_property <- function(element_names, property_values) {
    for (element_name in element_names) {
      if (element_is_drawn(complete_plot_theme, element_name)) {
        text_properties[[element_name]] <<- modifyList(text_properties[[element_name]] %||% list(), property_values)
      }
    }
  }
  for (spec_field in names(theme_text_elements)) {
    font_pt <- lookup_panel_spec(panel_specs, plot_id, spec_field, default = NA_real_)
    if (!is.na(font_pt)) add_text_property(theme_text_elements[[spec_field]], list(size = font_pt))
    # Each size column has a style column of the same name (title_pt -> title_face).
    font_face <- lookup_panel_spec(panel_specs, plot_id, str_replace(spec_field, "_pt$", "_face"),
                                   default = NA_character_)
    if (!is.na(font_face)) add_text_property(theme_text_elements[[spec_field]], list(face = font_face))
  }
  x_text_angle <- lookup_panel_spec(panel_specs, plot_id, "x_text_angle", default = NA_real_)
  if (!is.na(x_text_angle) && x_text_angle != 0) {
    # Rotated labels end at their tick: right-aligned, and centred on the tick at 90 degrees.
    add_text_property(c("axis.text.x", "axis.text.x.bottom"),
                      list(angle = x_text_angle, hjust = 1, vjust = if (abs(x_text_angle) == 90) 0.5 else 1))
  }
  for (element_name in names(text_properties)) {
    theme_settings[[element_name]] <- do.call(element_text, text_properties[[element_name]])
  }
  for (spec_field in names(theme_line_elements)) {
    line_pt <- lookup_panel_spec(panel_specs, plot_id, spec_field, default = NA_real_)
    if (is.na(line_pt)) next
    for (element_name in theme_line_elements[[spec_field]]) {
      if (element_is_drawn(complete_plot_theme, element_name)) {
        theme_settings[[element_name]] <- element_line(linewidth = line_pt_to_ggplot_linewidth(line_pt))
      }
    }
  }
  # Legend key size: ggplot2 sizes keys from its base font (11 pt by default),
  # not from the legend text size, so small text needs smaller keys.
  legend_key_mm <- lookup_panel_spec(panel_specs, plot_id, "legend_key_mm", default = NA_real_)
  if (!is.na(legend_key_mm)) {
    theme_settings$legend.key.size <- unit(legend_key_mm, "mm")
  }
  legend_position <- lookup_panel_spec(panel_specs, plot_id, "legend_position", default = NA_character_)
  if (!is.na(legend_position)) {
    theme_settings$legend.position <- legend_position
  }
  # Several legends (e.g. dot size and colour) stacked or side by side.
  legend_box_layout <- lookup_panel_spec(panel_specs, plot_id, "legend_box_layout", default = NA_character_)
  if (!is.na(legend_box_layout)) {
    theme_settings$legend.box <- legend_box_layout
  }
  # One distance for the space around the legend. ggplot2 sizes it from its
  # base font (11 pt spacing plus a 5.5 pt margin by default), which the
  # toolkit never changes. The value is the space between the plot and the
  # legend. The legend's margin is 0, so it does not push the plot away from
  # the box edge, unless the legend has a visible frame (the keys then stay
  # the same distance inside it) or sits inside the panel (the distance from
  # the panel edge). Several legends, stacked or side by side, are the same
  # distance apart.
  legend_spacing_mm <- lookup_panel_spec(panel_specs, plot_id, "legend_spacing_mm", default = NA_real_)
  if (!is.na(legend_spacing_mm)) {
    legend_position_used <- theme_settings$legend.position %||% complete_plot_theme$legend.position
    legend_inside <- identical(legend_position_used, "inside") || is.numeric(legend_position_used)
    legend_margin_mm <- if (legend_inside || legend_has_frame(complete_plot_theme)) legend_spacing_mm else 0
    theme_settings$legend.box.spacing <- unit(legend_spacing_mm, "mm")
    # Both directions, because a plot's own theme may set either one directly.
    theme_settings$legend.spacing.x <- unit(legend_spacing_mm, "mm")
    theme_settings$legend.spacing.y <- unit(legend_spacing_mm, "mm")
    theme_settings$legend.margin <- margin(legend_margin_mm, legend_margin_mm, legend_margin_mm, legend_margin_mm,
                                           unit = "mm")
  }
  if (!is.null(font_family) && !is.na(font_family) && font_family != "") {
    theme_settings$text <- element_text(family = font_family)
  }
  do.call(theme, theme_settings)
}

# ---- Layer part of figure_style() --------------------------------------------

text_geom_classes <- c("GeomText", "GeomLabel", "GeomTextRepel", "GeomLabelRepel")

# Solid point shapes. For these, ggplot2's stroke adds a fixed amount to every
# dot (and draws a same-colour border on shape 19), so small dots stop
# shrinking. Outline-only shapes (0-14) are drawn by the stroke, and shapes
# 21-25 have a border of their own colour: both keep their stroke.
solid_point_shapes <- 15:20

# The fixed shape of a point layer: set in the layer, or the theme's default.
layer_point_shape <- function(point_layer, complete_plot_theme) {
  point_shape <- point_layer$aes_params$shape %||% complete_plot_theme$geom$pointshape %||% 19
  if (is.character(point_shape)) point_shape <- translate_shape_string(point_shape)
  point_shape
}

# Aesthetics a layer maps to data. The layer's mapping overrides the inherited
# plot mapping, as in ggplot2. Aesthetics mapped to NULL are not mapped: Seurat's
# DimPlot maps shape and alpha to NULL, and aes(shape = NULL) removes an
# inherited shape.
layer_mapped_aesthetics <- function(plot_layer, plot_mapping) {
  layer_mapping <- as.list(plot_layer$mapping)
  if (isTRUE(plot_layer$inherit.aes)) {
    inherited_mapping <- as.list(plot_mapping)
    layer_mapping <- c(layer_mapping, inherited_mapping[setdiff(names(inherited_mapping), names(layer_mapping))])
  }
  names(layer_mapping)[!map_lgl(layer_mapping, is.null)]
}

# Fixed layer settings the table may change. A setting is skipped for a layer
# when the layer (or the inherited plot mapping) maps it to data, so a table
# value can never override an aesthetic that encodes data.
apply_permitted_layer_settings <- function(plot, panel_specs, plot_id) {
  point_size_ggplot <- lookup_panel_spec(panel_specs, plot_id, "point_size_ggplot", default = NA_real_)
  label_text_pt <- lookup_panel_spec(panel_specs, plot_id, "label_text_pt", default = NA_real_)
  label_text_face <- lookup_panel_spec(panel_specs, plot_id, "label_text_face", default = NA_character_)
  line_width_pt <- lookup_panel_spec(panel_specs, plot_id, "line_width_pt", default = NA_real_)
  fixed_alpha <- lookup_panel_spec(panel_specs, plot_id, "alpha", default = NA_real_)
  complete_plot_theme <- if (!is.na(point_size_ggplot)) complete_theme(plot$theme) else NULL

  plot$layers <- map(plot$layers, \(original_layer) {
    mapped_aesthetics <- layer_mapped_aesthetics(original_layer, plot$mapping)
    layer_aesthetics <- original_layer$geom$aesthetics()
    is_text_layer <- inherits(original_layer$geom, text_geom_classes)
    new_settings <- list()
    if (is_text_layer && !is.na(label_text_pt)) {
      new_settings$size <- font_pt_to_geom_text_size(label_text_pt)
    }
    if (is_text_layer && !is.na(label_text_face)) {
      new_settings$fontface <- label_text_face
    }
    if (!is_text_layer && !is.na(point_size_ggplot) && inherits(original_layer$geom, "GeomPoint")) {
      new_settings$size <- point_size_ggplot
      # With a fixed size, solid dots also get no stroke, so that the size alone
      # sets the visible dot (no minimum). Only where the size and shape are fixed.
      if (!any(c("size", "shape") %in% mapped_aesthetics) &&
          isTRUE(layer_point_shape(original_layer, complete_plot_theme) %in% solid_point_shapes)) {
        new_settings$stroke <- 0
      }
    }
    if (!is.na(line_width_pt) && "linewidth" %in% layer_aesthetics) {
      new_settings$linewidth <- line_pt_to_ggplot_linewidth(line_width_pt)
    }
    if (!is.na(fixed_alpha) && "alpha" %in% layer_aesthetics) {
      new_settings$alpha <- fixed_alpha
    }
    new_settings <- new_settings[!names(new_settings) %in% mapped_aesthetics]
    if (length(new_settings) == 0) {
      return(original_layer)
    }
    # Copy the layer so the original plot object is not modified.
    restyled_layer <- ggproto(NULL, original_layer)
    restyled_layer$aes_params <- modifyList(original_layer$aes_params, new_settings)
    restyled_layer
  })
  plot
}

# ---- Assembly copies ---------------------------------------------------------

# Name under which the assembly-copy device is found by knitr (knitr looks up
# devices it does not know by name, in the environment the document runs in).
assembly_copy_device_name <- "figure_assembly_copy_device"

# Plot objects that are drawn when printed. In a figure chunk without a
# placeholder, these are drawn into the assembly copy directly.
printed_plot_classes <- c("ggplot", "eulergram", "upset")

# A chunk whose code calls one of these placeholders saves its own assembly copy.
placeholder_call_pattern <- "\\b(figure_style|figure_pheatmap|figure_euler_plot|figure_upset|figure_combine)\\s*\\("

# Panel size in inches. A size missing from the table falls back to the
# chunk's own size; a missing height with fig.asp set follows the panel width.
assembly_plot_size_inches <- function(panel_specs, plot_id, chunk_width_inches, chunk_height_inches,
                                      chunk_aspect_ratio = NULL) {
  width_mm <- lookup_panel_spec(panel_specs, plot_id, "width_mm", default = NA_real_)
  height_mm <- lookup_panel_spec(panel_specs, plot_id, "height_mm", default = NA_real_)
  width_inches <- if (!is.na(width_mm)) millimetre_to_inch(width_mm) else chunk_width_inches
  height_inches <- if (!is.na(height_mm)) {
    millimetre_to_inch(height_mm)
  } else if (is.numeric(chunk_aspect_ratio)) {
    width_inches * chunk_aspect_ratio
  } else {
    chunk_height_inches
  }
  c(width = width_inches, height = height_inches)
}

# Which drawing a placeholder call is part of: "single_plot" (the placeholder
# saves its own assembly copy), or one of figure_combine()'s two runs:
# "assembly_run" (it returns the restyled plot) or "report_run" (it returns
# the plot as written).
placeholder_run <- function(assembly_state) {
  assembly_state$placeholder_run %||% "single_plot"
}

# TRUE in a figure chunk during a render (the option hook set its output prefix).
is_figure_chunk <- function(assembly_state, plot_id) {
  !is.null(plot_id) && !is.null(assembly_state$output_prefixes[[plot_id]])
}

# For a placeholder: the path and size of the chunk's next assembly copy
# (<plot_id>-1.svg, then -2.svg, ...). Counting them also tells the
# assembly-copy device that this chunk's plots are already saved.
next_assembly_copy <- function(assembly_state, panel_specs, plot_id) {
  plot_number <- (assembly_state$assembly_copy_counts[[plot_id]] %||% 0L) + 1L
  assembly_state$assembly_copy_counts[[plot_id]] <- plot_number
  chunk_options <- knitr::opts_current$get()
  list(path = paste0(assembly_state$output_prefixes[[plot_id]], "-", plot_number, ".svg"),
       size_inches = assembly_plot_size_inches(panel_specs, plot_id, chunk_options$fig.width,
                                               chunk_options$fig.height, chunk_options$fig.asp))
}

# Draws one assembly copy into its SVG file with the same svglite settings the
# assembly files have always had, then returns to knitr's device.
draw_assembly_copy <- function(assembly_copy, draw_plot) {
  dir.create(dirname(assembly_copy$path), recursive = TRUE, showWarnings = FALSE)
  previous_device <- grDevices::dev.cur()
  svglite::svglite(assembly_copy$path, width = assembly_copy$size_inches[["width"]],
                   height = assembly_copy$size_inches[["height"]], fix_text_size = FALSE, bg = "transparent")
  on.exit({
    grDevices::dev.off()
    if (previous_device > 1) grDevices::dev.set(previous_device)
  }, add = TRUE)
  draw_plot()
  invisible(assembly_copy$path)
}

# Second knitr device of every figure chunk; knitr redraws its recording of
# each plot into it after saving the report copy. If a placeholder in the
# chunk has already saved the assembly copy (restyled), the device discards
# the drawing; otherwise it opens <plot_id>-<n>.svg at the panel size.
make_assembly_copy_device <- function(panel_specs, assembly_state) {
  function(filename, width, height, ...) {
    plot_id <- current_chunk_label()
    if (!is_figure_chunk(assembly_state, plot_id) || (assembly_state$assembly_copy_counts[[plot_id]] %||% 0L) > 0L) {
      grDevices::pdf(file = NULL, width = width, height = height)
      return(invisible(NULL))
    }
    plot_number <- str_match(filename, "-([0-9]+)\\.svg$")[, 2]
    plot_size_inches <- assembly_plot_size_inches(panel_specs, plot_id, width, height,
                                                  knitr::opts_current$get("fig.asp"))
    svg_path <- paste0(assembly_state$output_prefixes[[plot_id]], "-", plot_number, ".svg")
    dir.create(dirname(svg_path), recursive = TRUE, showWarnings = FALSE)
    svglite::svglite(svg_path, width = plot_size_inches[["width"]], height = plot_size_inches[["height"]],
                     fix_text_size = FALSE, bg = "transparent")
    invisible(NULL)
  }
}

# ---- Knitr option hook -------------------------------------------------------

# Leaves the chunk's own size, device and display settings as written (they
# draw the report copy) and adds the assembly-copy device after its devices.
make_chunk_option_hook <- function(panel_specs, project_settings, assembly_directory, draft_mode, assembly_state) {
  function(chunk_options) {
    plot_id <- chunk_options$label
    figure_name <- figure_for_plot(plot_id, panel_specs, project_settings$figure_label_pattern)
    if (is.na(figure_name)) {
      return(chunk_options) # not part of any figure: chunk left exactly as written
    }
    plot_folder <- if (draft_mode) "plots" else "final_plots"
    # Assembly copies, and elements moved to annotations, are saved with this prefix.
    assembly_state$output_prefixes[[plot_id]] <- file.path(assembly_directory, "drafting", figure_name,
                                                           plot_folder, plot_id)
    assembly_state$moved_labels[[plot_id]] <- NULL
    # The kinds of text drawn are recorded afresh at each render (only placeholders record them).
    assembly_state$text_columns[[plot_id]] <- NULL
    unlink(text_columns_file_path(assembly_state$output_prefixes[[plot_id]]))
    assembly_state$assembly_copy_counts[[plot_id]] <- 0L
    # Turns on the plot-count check after the chunk (make_plot_count_hook()).
    chunk_options$figure_assembly_plot_count <- figure_name
    # A chunk with a placeholder is left exactly as written: its placeholder
    # saves the assembly copy. Only chunks without one get the second device,
    # because with two devices knitr records the chunk's plots on its hidden
    # PDF device instead of the report's own device.
    if (any(str_detect(chunk_options$code, placeholder_call_pattern))) {
      return(chunk_options)
    }
    # Plot objects the chunk prints (a ggplot, an Euler or UpSet plot) are drawn
    # into the assembly copy directly, as a placeholder would, so their text is
    # measured on the SVG device. knitr's own printing then draws the report copy.
    report_render <- chunk_options$render
    chunk_options$render <- function(x, ...) {
      if (inherits(x, printed_plot_classes) && is_figure_chunk(assembly_state, plot_id)) {
        draw_assembly_copy(next_assembly_copy(assembly_state, panel_specs, plot_id), \() print(x))
      }
      if (is.function(report_render)) report_render(x, ...) else knitr::knit_print(x, ...)
    }
    # knitr needs one file extension per device; the report devices keep theirs.
    report_devices <- chunk_options$dev %||% "pdf"
    report_extensions <- chunk_options$fig.ext %||%
      utils::getFromNamespace("dev2ext", "knitr")(list(dev = report_devices))
    chunk_options$dev <- c(report_devices, assembly_copy_device_name)
    chunk_options$fig.ext <- c(report_extensions, "svg")
    chunk_options
  }
}

# ---- Entry point -------------------------------------------------------------

#' Start figure assembly in a figures document
#'
#' @param draft_mode TRUE while drafting (plots go to drafting/<Figure>/plots/);
#'   FALSE for the final render (plots go to drafting/<Figure>/final_plots/ and
#'   each figure's latest canvas is compared with the tables first).
#' @param assembly_directory Folder created by install_figure_assembly().
#' @param on_canvas_mismatch What the final render does when a canvas and the
#'   tables disagree: "stop" (default) or "use_table".
#' @return A list of placeholder functions and the loaded tables.
start_figure_assembly <- function(draft_mode = TRUE,
                                  assembly_directory = "figure_assembly",
                                  on_canvas_mismatch = c("stop", "use_table")) {
  on_canvas_mismatch <- match.arg(on_canvas_mismatch)
  if (!requireNamespace("svglite", quietly = TRUE)) {
    stop("The svglite package is required: install.packages(\"svglite\")", call. = FALSE)
  }
  project_settings <- read_project_settings(file.path(assembly_directory, "settings", "project_settings.tsv"))
  panel_specs <- read_panel_specs(file.path(assembly_directory, "specs", "panel_specs.tsv"))
  figure_layout <- read_figure_layout(file.path(assembly_directory, "specs", "figure_layout.tsv"))
  # The placeholders draw with the common text theme in every empty text cell
  # (never written back); a value in a plot's row stays an exception.
  common_text_theme <- read_common_text_theme(project_settings)
  styling_specs <- apply_common_text_theme(panel_specs, common_text_theme)

  # Reports, labels and plot files (assembly_project_checks.R); findings go to
  # the render log and to this report's file in drafting/project_checks/.
  # Only during a render: the checks protect what a render writes, and chunks
  # run by hand write nothing.
  project_findings <- if (is_rendering()) run_project_checks_at_render(assembly_directory, draft_mode)

  if (!draft_mode && is_rendering()) {
    # Its messages and its stop reason are also recorded in drafting/project_checks/:
    # from the hidden setup chunk they reach neither the report nor the render log.
    withCallingHandlers(
      stop_if_canvases_disagree_with_tables(assembly_directory, panel_specs, figure_layout, on_canvas_mismatch,
                                            common_text_theme),
      message = function(canvas_message) record_render_event(assembly_directory, conditionMessage(canvas_message)),
      error = function(canvas_error) {
        record_render_event(assembly_directory, paste0("Final render stopped before anything was drawn: ",
                                                       conditionMessage(canvas_error)))
      }
    )
  }

  # Shared by the hook and the placeholders during one render.
  assembly_state <- new.env()
  assembly_state$output_prefixes <- list()
  assembly_state$moved_labels <- list()
  assembly_state$text_columns <- list()
  assembly_state$assembly_copy_counts <- list()

  if (is_rendering()) {
    assign(assembly_copy_device_name, make_assembly_copy_device(panel_specs, assembly_state),
           envir = knitr::knit_global())
  }
  if (requireNamespace("knitr", quietly = TRUE)) {
    knitr::opts_hooks$set(fig.width = make_chunk_option_hook(
      panel_specs, project_settings, assembly_directory, draft_mode, assembly_state
    ))
    knitr::knit_hooks$set(figure_assembly_plot_count = make_plot_count_hook(assembly_directory, draft_mode))
  }

  font_family <- project_settings$font_family

  figure_style <- function(plot_id = current_chunk_label()) {
    structure(list(plot_id = plot_id, panel_specs = styling_specs, font_family = font_family,
                   assembly_state = assembly_state),
              class = "figure_style_request")
  }

  figure_pheatmap <- function(..., plot_id = current_chunk_label()) {
    if (!is_rendering()) {
      note_drawn_as_written()
      return(pheatmap::pheatmap(...))
    }
    if (!is_figure_chunk(assembly_state, plot_id) || placeholder_run(assembly_state) == "report_run") {
      return(pheatmap::pheatmap(...))
    }
    pheatmap_arguments <- list(...)
    permitted_arguments <- c(
      heatmap_font_pt = "fontsize", heatmap_row_font_pt = "fontsize_row",
      heatmap_col_font_pt = "fontsize_col"
    )
    for (spec_field in names(permitted_arguments)) {
      font_pt <- lookup_panel_spec(styling_specs, plot_id, spec_field, default = NA_real_)
      if (!is.na(font_pt)) pheatmap_arguments[[permitted_arguments[[spec_field]]]] <- font_pt
    }
    record_text_columns(assembly_state, plot_id, names(permitted_arguments))
    cell_border <- lookup_panel_spec(styling_specs, plot_id, "heatmap_cell_border", default = NULL)
    if (!is.null(cell_border)) pheatmap_arguments$border_color <- cell_border
    # pheatmap measures text on a hidden device of its own and then switches to
    # another open device, so it builds the heatmap without drawing it, and the
    # heatmap is drawn into the assembly copy here.
    call_asks_for_silent <- isTRUE(pheatmap_arguments$silent)
    pheatmap_arguments$silent <- TRUE
    restyled_heatmap <- do.call(pheatmap::pheatmap, pheatmap_arguments)
    if (placeholder_run(assembly_state) == "assembly_run") {
      # Inside figure_combine(): back to the combined panel's SVG device; drawn
      # there now only if the call itself would have drawn it.
      grDevices::dev.set(assembly_state$combined_panel_device)
      if (!call_asks_for_silent) {
        grid::grid.newpage()
        grid::grid.draw(restyled_heatmap$gtable)
      }
      return(invisible(restyled_heatmap))
    }
    draw_assembly_copy(next_assembly_copy(assembly_state, panel_specs, plot_id), \() {
      grid::grid.newpage()
      grid::grid.draw(restyled_heatmap$gtable)
    })
    pheatmap::pheatmap(...) # the report copy, as written
  }

  figure_euler_plot <- function(euler_fit, ..., plot_id = current_chunk_label()) {
    if (!is_rendering()) {
      note_drawn_as_written()
      return(plot(euler_fit, ...))
    }
    if (!is_figure_chunk(assembly_state, plot_id) || placeholder_run(assembly_state) == "report_run") {
      return(plot(euler_fit, ...))
    }
    plot_arguments <- list(...)
    # eulerr text settings are lists of graphical parameters; a style is given
    # as eulerr's numeric font (1 plain, 2 bold, 3 italic, 4 bold italic).
    euler_text_settings <- function(column_prefix) {
      font_pt <- lookup_panel_spec(styling_specs, plot_id, paste0(column_prefix, "_pt"), default = NA_real_)
      font_face <- lookup_panel_spec(styling_specs, plot_id, paste0(column_prefix, "_face"), default = NA_character_)
      compact(list(fontsize = if (!is.na(font_pt)) font_pt,
                   font = if (!is.na(font_face)) match(font_face, c("plain", "bold", "italic", "bold.italic"))))
    }
    set_euler_text <- function(current_setting, new_settings) {
      if (length(new_settings) == 0 || isFALSE(current_setting)) {
        return(current_setting)
      }
      if (is.null(current_setting) || isTRUE(current_setting)) {
        return(new_settings)
      }
      # A style written as fontface in the call would compete with font.
      if (!is.null(new_settings$font)) current_setting$fontface <- NULL
      modifyList(current_setting, new_settings)
    }
    euler_text_columns <- character()
    # eulerr's default draws set names only without a legend (labels = identical(legend, FALSE)).
    labels_by_default <- is.null(plot_arguments$legend) || isFALSE(plot_arguments$legend)
    if (is.null(plot_arguments$labels) && !labels_by_default) plot_arguments$labels <- FALSE
    if (!isFALSE(plot_arguments$labels)) {
      euler_text_columns <- c(euler_text_columns, "euler_label_pt", "euler_label_face")
      plot_arguments$labels <- set_euler_text(plot_arguments$labels, euler_text_settings("euler_label"))
    }
    # Set names moved to annotations: drawn without them, names recorded for the canvas.
    moved_elements <- parse_moved_elements(lookup_panel_spec(styling_specs, plot_id, "move_to_annotations",
                                                             default = NA_character_))
    if ("set names" %in% moved_elements && !isFALSE(plot_arguments$labels)) {
      record_moved_labels(assembly_state, plot_id, rownames(euler_fit$ellipses), "set name")
      plot_arguments$labels <- FALSE
    }
    # Quantities are shown only when the original call enables them.
    if (!is.null(plot_arguments$quantities) && !isFALSE(plot_arguments$quantities)) {
      euler_text_columns <- c(euler_text_columns, "euler_quantity_pt", "euler_quantity_face")
      plot_arguments$quantities <- set_euler_text(plot_arguments$quantities, euler_text_settings("euler_quantity"))
    }
    # Title (main): only resized and restyled, its wording stays as written in
    # the call. eulerr multiplies the title's fontsize by cex (1.5 by default),
    # so cex is set to 1 when the size is set.
    title_settings <- euler_text_settings("title")
    if (!is.null(title_settings$fontsize)) title_settings$cex <- 1
    if (!is.null(plot_arguments$main)) {
      euler_text_columns <- c(euler_text_columns, "title_pt", "title_face")
      if (length(title_settings) > 0) {
        plot_arguments$main <- if (is.list(plot_arguments$main)) {
          set_euler_text(plot_arguments$main, title_settings)
        } else {
          c(list(label = plot_arguments$main), title_settings)
        }
      }
    }
    record_text_columns(assembly_state, plot_id, euler_text_columns)
    if (placeholder_run(assembly_state) == "assembly_run") {
      return(do.call(plot, c(list(euler_fit), plot_arguments))) # combined by figure_combine()
    }
    # plot() of an euler fit returns a plot object that is drawn when printed.
    draw_assembly_copy(next_assembly_copy(assembly_state, panel_specs, plot_id),
                       \() print(do.call(plot, c(list(euler_fit), plot_arguments))))
    plot(euler_fit, ...) # the report copy, as written
  }

  figure_upset <- function(..., plot_id = current_chunk_label()) {
    if (!is_rendering()) {
      note_drawn_as_written()
      return(UpSetR::upset(...))
    }
    if (!is_figure_chunk(assembly_state, plot_id) || placeholder_run(assembly_state) == "report_run") {
      return(UpSetR::upset(...))
    }
    upset_arguments <- list(...)
    upset_text_scale <- lookup_panel_spec(panel_specs, plot_id, "upset_text_scale", default = NA_real_)
    if (!is.na(upset_text_scale)) upset_arguments$text.scale <- upset_text_scale
    if (placeholder_run(assembly_state) == "assembly_run") {
      return(do.call(UpSetR::upset, upset_arguments)) # combined by figure_combine()
    }
    # upset() returns a plot object that is drawn when printed.
    draw_assembly_copy(next_assembly_copy(assembly_state, panel_specs, plot_id),
                       \() print(do.call(UpSetR::upset, upset_arguments)))
    UpSetR::upset(...) # the report copy, as written
  }

  # Wraps the code of a figure chunk that combines several plots into one
  # panel, e.g. figure_combine({ plot_list <- ...; gridExtra::grid.arrange(...) }).
  # During a render the code runs twice in the chunk's environment:
  # 1. Assembly run: placeholders return restyled plots, and the combined
  #    panel is saved as one assembly copy (<plot_id>-1.svg).
  # 2. Report run: placeholders return the plots as written, and knitr shows
  #    the combined plot in the report.
  # The random-number state is reset before the report run, so the chunk and
  # later chunks get the same random numbers as with a single run.
  figure_combine <- function(combining_code, plot_id = current_chunk_label()) {
    combining_expression <- substitute(combining_code)
    calling_environment <- parent.frame()
    run_combining_code <- function() withVisible(eval(combining_expression, calling_environment))
    return_as_run <- function(code_result) {
      if (code_result$visible) code_result$value else invisible(code_result$value)
    }
    if (!is_rendering()) {
      note_drawn_as_written()
      return(return_as_run(run_combining_code()))
    }
    if (!is_figure_chunk(assembly_state, plot_id)) {
      return(return_as_run(run_combining_code()))
    }
    random_state <- get0(".Random.seed", envir = globalenv(), inherits = FALSE)
    on.exit(assembly_state$placeholder_run <- NULL, add = TRUE)
    assembly_state$placeholder_run <- "assembly_run"
    draw_assembly_copy(next_assembly_copy(assembly_state, panel_specs, plot_id), \() {
      assembly_state$combined_panel_device <- grDevices::dev.cur()
      combined_panel <- run_combining_code()
      grDevices::dev.set(assembly_state$combined_panel_device)
      if (combined_panel$visible) print(combined_panel$value) # e.g. a patchwork object
    })
    if (is.null(random_state)) {
      rm(".Random.seed", envir = globalenv())
    } else {
      assign(".Random.seed", random_state, envir = globalenv())
    }
    assembly_state$placeholder_run <- "report_run"
    return_as_run(run_combining_code())
  }

  # Sizes for text and lines that a chunk draws itself, e.g. shared headers
  # above the plots of a combined panel: the plot's title size and style (its
  # row, else the common title setting, else the journal's largest text size)
  # and its line width (its row, else the project line width). The canvas card
  # then shows the title setting, so `title` and `lines` on the card set them.
  figure_header_style <- function(plot_id = current_chunk_label()) {
    journal_preset <- select_journal_preset(
      read_journal_presets(file.path(assembly_directory, "settings", "journal_presets.tsv")),
      project_settings$journal
    )
    if (is_rendering()) record_text_columns(assembly_state, plot_id, c("title_pt", "title_face"))
    list(
      text_pt = lookup_panel_spec(styling_specs, plot_id, "title_pt",
                                  default = as.numeric(journal_preset$max_font_pt)),
      text_face = lookup_panel_spec(styling_specs, plot_id, "title_face", default = "plain"),
      line_pt = lookup_panel_spec(styling_specs, plot_id, "line_width_pt",
                                  default = project_line_width_pt(project_settings, journal_preset)),
      font_family = if (is.null(font_family) || is.na(font_family)) "" else font_family
    )
  }

  list(
    figure_style = figure_style,
    figure_pheatmap = figure_pheatmap,
    figure_euler_plot = figure_euler_plot,
    figure_upset = figure_upset,
    figure_combine = figure_combine,
    figure_header_style = figure_header_style,
    panel_specs = panel_specs,
    figure_layout = figure_layout,
    project_settings = project_settings,
    project_findings = project_findings,
    draft_mode = draft_mode
  )
}

# ---- Moving elements to annotations --------------------------------------------

moved_element_names <- list(ggplot = c("legend", "strip labels", "point labels"), euler = c("set names"))

parse_moved_elements <- function(stored_value) {
  if (is.null(stored_value) || is.na(stored_value) || stored_value == "") {
    return(character())
  }
  str_trim(tolower(str_split_1(stored_value, ",")))
}

# Records words (facet labels, set names) that the canvas build will place as
# editable text annotations. Written next to the plot file; nothing is written
# outside a knitr render of a figure chunk.
record_moved_labels <- function(assembly_state, plot_id, labels, label_kind) {
  output_prefix <- assembly_state$output_prefixes[[plot_id]]
  if (is.null(output_prefix)) {
    return(invisible(FALSE))
  }
  assembly_state$moved_labels[[plot_id]] <- bind_rows(assembly_state$moved_labels[[plot_id]],
                                                      tibble(label = labels, label_kind = label_kind))
  dir.create(dirname(output_prefix), recursive = TRUE, showWarnings = FALSE)
  write_tsv(assembly_state$moved_labels[[plot_id]], paste0(output_prefix, "-moved-labels.tsv"))
  invisible(TRUE)
}

# ---- Kinds of text a plot draws --------------------------------------------------

# Records the panel_specs.tsv text columns (sizes and styles) of the kinds of
# text an assembly copy draws, in <plot_id>-text-columns.tsv next to the plot
# file. The canvas cards show common values only for these, so a card lists
# no common subtitle size for a plot without a subtitle. Nothing is written
# outside a knitr render of a figure chunk.
record_text_columns <- function(assembly_state, plot_id, text_columns) {
  output_prefix <- assembly_state$output_prefixes[[plot_id]]
  if (is.null(output_prefix)) {
    return(invisible(FALSE))
  }
  assembly_state$text_columns[[plot_id]] <- union(assembly_state$text_columns[[plot_id]], text_columns)
  dir.create(dirname(output_prefix), recursive = TRUE, showWarnings = FALSE)
  write_tsv(tibble(column_name = assembly_state$text_columns[[plot_id]]), text_columns_file_path(output_prefix))
  invisible(TRUE)
}

text_columns_file_path <- function(output_prefix) paste0(output_prefix, "-text-columns.tsv")

# Size and style columns for each kind of text a ggplot2 plot draws, read from
# the built plot (needs an open graphics device, as when the plot is drawn).
ggplot_text_columns_drawn <- function(plot) {
  # Warnings and messages of the build (e.g. removed rows) come once, when the plot is drawn.
  plot_table <- suppressMessages(suppressWarnings(ggplotGrob(plot)))
  drawn_parts <- plot_table$layout$name[!vapply(plot_table$grobs, inherits, TRUE, "zeroGrob")]
  complete_plot_theme <- complete_theme(plot$theme)
  # Axes are kept as parts even when their text is switched off (e.g. theme_void()).
  axis_text_drawn <- any(str_starts(drawn_parts, "axis-")) &&
    (element_is_drawn(complete_plot_theme, "axis.text.x") || element_is_drawn(complete_plot_theme, "axis.text.y"))
  legend_drawn <- any(str_starts(drawn_parts, "guide-box"))
  kinds_drawn <- c(
    title = "title" %in% drawn_parts,
    subtitle = "subtitle" %in% drawn_parts,
    caption = "caption" %in% drawn_parts,
    axis_title = any(str_detect(drawn_parts, "^(xlab|ylab)-")),
    axis_text = axis_text_drawn,
    legend_title = legend_drawn,
    legend_text = legend_drawn,
    strip_text = any(str_starts(drawn_parts, "strip-")),
    label_text = any(vapply(plot$layers, \(plot_layer) inherits(plot_layer$geom, text_geom_classes), TRUE))
  )
  c(as.vector(rbind(paste0(names(kinds_drawn)[kinds_drawn], "_pt"), paste0(names(kinds_drawn)[kinds_drawn], "_face"))),
    if (legend_drawn) "legend_spacing_mm") # the card shows the common legend spacing too
}

# Saves the plot's legend (keys and text, already restyled) as its own SVG.
save_plot_legend <- function(plot, legend_path) {
  plot_table <- ggplotGrob(plot)
  legend_grobs <- plot_table$grobs[str_starts(plot_table$layout$name, "guide-box")]
  legend_grobs <- legend_grobs[!vapply(legend_grobs, inherits, TRUE, "zeroGrob")]
  if (length(legend_grobs) == 0) {
    return(invisible(FALSE))
  }
  legend_grob <- legend_grobs[[1]]
  legend_width_mm <- grid::convertWidth(sum(legend_grob$widths), "mm", valueOnly = TRUE)
  legend_height_mm <- grid::convertHeight(sum(legend_grob$heights), "mm", valueOnly = TRUE)
  dir.create(dirname(legend_path), recursive = TRUE, showWarnings = FALSE)
  previous_device <- grDevices::dev.cur()
  svglite::svglite(legend_path, width = millimetre_to_inch(legend_width_mm),
                   height = millimetre_to_inch(legend_height_mm), fix_text_size = FALSE, bg = "transparent")
  grid::grid.draw(legend_grob)
  grDevices::dev.off()
  if (previous_device > 1) grDevices::dev.set(previous_device) # back to the assembly copy's device
  invisible(TRUE)
}

# Facet (strip) labels as shown in the plot.
facet_strip_labels <- function(plot) {
  facet_layout <- ggplot_build(plot)$layout$layout
  layout_columns <- c("PANEL", "ROW", "COL", "SCALE_X", "SCALE_Y", "AXIS_X", "AXIS_Y", "COORD")
  unique(as.character(unlist(facet_layout[setdiff(names(facet_layout), layout_columns)])))
}

# Multiplies sizes mapped to data (e.g. DotPlot dot size = % expressed). The
# mapping, legend values and relative sizes stay the same.
scale_mapped_sizes <- function(plot, size_factor) {
  size_scale_positions <- which(vapply(plot$scales$scales, \(scale) "size" %in% scale$aesthetics, TRUE))
  if (length(size_scale_positions) == 0) {
    return(plot)
  }
  plot$scales <- plot$scales$clone() # leave the original plot object untouched
  for (scale_position in size_scale_positions) {
    resized_scale <- plot$scales$scales[[scale_position]]$clone()
    original_palette <- resized_scale$palette
    resized_scale$palette <- function(values) original_palette(values) * size_factor
    plot$scales$scales[[scale_position]] <- resized_scale
  }
  plot
}

# `plot + figure_style()` lands here. Registered in the ggplot2 namespace so it
# works however this file was sourced.
add_figure_style_to_plot <- function(object, plot, ...) {
  if (!is_rendering()) {
    note_drawn_as_written()
    return(plot)
  }
  if (!is_figure_chunk(object$assembly_state, object$plot_id) ||
      placeholder_run(object$assembly_state) == "report_run") {
    return(plot) # not a figure chunk, or figure_combine()'s report run: drawn as written
  }
  restyled_plot <- apply_permitted_layer_settings(plot, object$panel_specs, object$plot_id)
  restyled_plot <- restyled_plot +
    build_appearance_theme(object$panel_specs, object$plot_id, object$font_family, restyled_plot)
  label_wording <- build_label_wording(object$panel_specs, object$plot_id)
  if (length(label_wording) > 0) restyled_plot <- restyled_plot + do.call(labs, label_wording)
  size_factor <- lookup_panel_spec(object$panel_specs, object$plot_id, "mapped_size_factor", default = NA_real_)
  if (!is.na(size_factor)) restyled_plot <- scale_mapped_sizes(restyled_plot, size_factor)

  moved_elements <- parse_moved_elements(lookup_panel_spec(object$panel_specs, object$plot_id,
                                                           "move_to_annotations", default = NA_character_))
  output_prefix <- object$assembly_state$output_prefixes[[object$plot_id]]
  # Kinds of text the plot draws, before elements move to annotations (moved
  # legends and labels keep their table sizes). Read where a device is open.
  plot_before_moving <- restyled_plot
  record_drawn_text <- \() record_text_columns(object$assembly_state, object$plot_id,
                                               ggplot_text_columns_drawn(plot_before_moving))
  plot_with_moved_legend <- NULL
  if ("legend" %in% moved_elements) {
    plot_with_moved_legend <- restyled_plot # its legend is saved with the assembly copy below
    restyled_plot <- restyled_plot + theme(legend.position = "none")
  }
  if ("strip labels" %in% moved_elements) {
    record_moved_labels(object$assembly_state, object$plot_id, facet_strip_labels(restyled_plot), "strip label")
    # Every strip-text element, because specific ones (strip.text.x.top, ...) override the general one.
    hidden_strip_text <- set_names(rep(list(element_blank()), length(theme_text_elements$strip_text_pt)),
                                   theme_text_elements$strip_text_pt)
    restyled_plot <- restyled_plot + do.call(theme, hidden_strip_text)
  }
  if ("point labels" %in% moved_elements) {
    # Text-label layers (geom_text, geom_label, ggrepel; e.g. Seurat's cluster
    # names from label = TRUE) are dropped; their words are recorded. Points,
    # colours and every other layer stay as they are.
    is_text_layer <- vapply(restyled_plot$layers, \(plot_layer) inherits(plot_layer$geom, text_geom_classes), TRUE)
    if (any(is_text_layer)) {
      built_layers <- ggplot_build(restyled_plot)$data
      point_labels <- unlist(map(built_layers[is_text_layer], \(layer_data) as.character(layer_data$label)))
      record_moved_labels(object$assembly_state, object$plot_id, point_labels, "point label")
      restyled_plot$layers <- restyled_plot$layers[!is_text_layer]
    }
  }
  if (placeholder_run(object$assembly_state) == "assembly_run") {
    # Inside figure_combine(): the combined panel's SVG device is open.
    record_drawn_text()
    if (!is.null(plot_with_moved_legend)) {
      save_plot_legend(plot_with_moved_legend, paste0(output_prefix, "-moved-legend.svg"))
    }
    return(restyled_plot)
  }
  draw_assembly_copy(next_assembly_copy(object$assembly_state, object$panel_specs, object$plot_id), \() {
    # Measured while the assembly copy's SVG device is open, so the legend's
    # text is sized like the plot's.
    record_drawn_text()
    if (!is.null(plot_with_moved_legend)) {
      save_plot_legend(plot_with_moved_legend, paste0(output_prefix, "-moved-legend.svg"))
    }
    print(restyled_plot)
  })
  plot # the report copy, as written
}

# Label wording from the table (labs() changes label text only). A typed \n
# (backslash, n) in the table means a line break; "/" is kept as written.
build_label_wording <- function(panel_specs, plot_id) {
  wording_fields <- c(title_text = "title", subtitle_text = "subtitle", caption_text = "caption",
                      x_title_text = "x", y_title_text = "y")
  label_wording <- list()
  for (spec_field in names(wording_fields)) {
    wording <- lookup_panel_spec(panel_specs, plot_id, spec_field, default = NA_character_)
    if (!is.na(wording)) {
      label_wording[[wording_fields[[spec_field]]]] <- str_replace_all(wording, "\\s*\\\\n\\s*", "\n")
    }
  }
  label_wording
}
registerS3method("ggplot_add", "figure_style_request", add_figure_style_to_plot,
                 envir = asNamespace("ggplot2"))
