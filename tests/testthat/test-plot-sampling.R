test_that("point budgets preserve each line's extrema, endpoints and gaps", {
    y <- c(0, 1, 100, -2, 1, 2, 0, 1, 3, -100, 0, 1)
    expect_identical(.line_positions(y, 6), c(1L, 3L, 4L, 9L, 10L, 12L))
    expect_identical(.line_positions(y, Inf), seq_along(y))
    y[5:7] <- NA
    expect_identical(.line_positions(y, 4), c(1L, 3L, 4L, 5L, 7L, 8L, 10L, 12L))
    expect_identical(.line_positions(rep(NA_real_, 10), 4), c(1L, 10L))
    for (invalid in list(0, -1, NA_real_, "100", c(1, 2), NULL)) {
        expect_error(plot_dave("unused", "unused", "unused", max_points = invalid),
                     "max_points")
    }
})

test_that("offline thinning is opt-in and works on time-ordered lines independently", {
    root <- local_runner_output(data.frame(instruction = "SiteA", simulation = "baseline"))
    frame <- data.frame(Lon = 150, Lat = -33, Year = 2024L,
        Day = rep(19:0, each = 2), patch = 0:1, total = rep(c(5, 6), 20))
    frame$total[c(7, 18, 27, 36)] <- c(50, -80, -30, 90)
    write_runner_output(root, frame)
    full <- plot_runner(root, "dave_lai")
    small <- plot_runner(root, "dave_lai", max_points = 8)
    expect_equal(full$data$value, frame$total)
    expect_equal(nrow(small$data), 8L)
    expect_equal(small$data$value, frame$total[c(1, 2, 7, 18, 27, 36, 39, 40)])
    expect_equal(length(unique(small$data$.plot_series)), 2L)
    expect_equal(nrow(ggplot2::ggplot_build(small)$data[[1]]), 8L)
})

test_that("zoom adds detail to the affected facet and reset restores the overview", {
    skip_if_not_installed("plotly", "4.12.0")
    withr::local_envvar(c(TZ = "UTC"))
    withr::local_pdf(tempfile(fileext = ".pdf"))
    dates <- as.POSIXct("2024-01-01", tz = "UTC") + 86400 * 0:99
    data <- plot_data(Date = rev(dates), site = c("A", "B"), patch = 0:1)
    saved <- data.table::copy(data)
    static <- .plot(data, NULL, FALSE, "site", "variable")
    widget <- .dave_interactive_plot(static, max_points = 40)
    traces <- widget$x$data
    expect_length(traces, 4L)
    for (trace in traces) {
        expect_lte(length(trace$x), 10L)
        expect_length(trace$text, 1L)
        trace_patch <- as.integer(grepl("Patch: 1", trace$text, fixed = TRUE))
        trace_site <- if (trace$xaxis == "x") "A" else "B"
        original <- data[patch == trace_patch & site == trace_site]
        index <- match(trace$x, format(original$Date, "%Y-%m-%d %H:%M:%S"))
        expect_equal(as.numeric(trace$y), original$value[index])
    }
    expect_match(traces[[1L]]$hovertemplate, "%{fullData.text}", fixed = TRUE)
    expect_equal(data, saved)
    expect_equal(nrow(static$data), 400L)
    expect_null(.dave_zoom_update(widget, static$data, list(autosize = TRUE)))

    zoom <- .dave_zoom_update(widget, static$data, list(
        "xaxis2.range[0]" = "2024-01-12", "xaxis2.range[1]" = "2024-01-16 00:00:00.000"))
    affected <- which(vapply(traces, function(tr) tr$xaxis == "x2", logical(1)))
    expect_equal(as.integer(zoom$indices), affected - 1L)
    expect_length(affected, 2L)
    for (i in seq_along(affected)) {
        x <- zoom$update$x[[i]]
        expect_false(is.unsorted(x))
        expect_true(all(format(dates[11:17], "%Y-%m-%d %H:%M:%S") %in% x))
        expect_equal(length(zoom$update$y[[i]]), length(x))
        expect_equal(length(zoom$update$customdata[[i]]), length(x))
    }
    reset <- .dave_zoom_update(widget, static$data, list(xaxis2.autorange = TRUE))
    expect_equal(reset$update$x, lapply(traces[affected], `[[`, "x"))
    expect_equal(reset$update$y, lapply(traces[affected], `[[`, "y"))
    full <- .dave_interactive_plot(static, max_points = Inf)
    expect_null(attr(full, "sampling"))
    expect_true(all(lengths(lapply(full$x$data, `[[`, "x")) == 100L))
})

test_that("runner zoom updates the browser only and leaves downloads at full resolution", {
    skip_if_not_installed("shiny")
    skip_if_not_installed("plotly", "4.12.0")
    withr::local_pdf(tempfile(fileext = ".pdf"))
    root <- local_runner_output(data.frame(instruction = "SiteA", simulation = "baseline"))
    write_runner_output(root, data.frame(Lon = 150, Lat = -33, Year = 2024L,
                                          Day = 0:99, total = 1:100))
    calls <- list()
    session <- shiny::MockShinySession$new()
    session$sendCustomMessage <- function(type, message) {
        if (type == "plotly-calls") calls[[length(calls) + 1L]] <<- message
    }
    shiny::testServer(.runner_shiny_server(root, 10, 0, max_points = 10), {
        session$setInputs(instruction_files = "SiteA", simulations = "baseline",
            outputs = "dave_lai", column_mode = "common", yaxis = "auto",
            facet = "column", colour = "simulation")
        expect_lte(length(interactive_plot()$x$data[[1L]]$x), 10L)
        expect_match(output$plot_summary$html, "Zoom in for more detail", fixed = TRUE)
        session$setInputs(`plotly_relayout-A` = '{"xaxis.range":["2024-01-03","2024-01-08"]}')
        expect_length(calls, 1L)
        expect_identical(calls[[1L]]$method, "restyle")
        expect_true(all(3:8 %in% calls[[1L]]$args[[1L]]$y[[1L]]))
        expect_equal(nrow(plot()$data), 100L)
        expect_equal(nrow(data.table::fread(output$download_data)), 100L)
        expect_false(grepl("max_points", output$code))
        expect_false(".plot_series" %in% names(data()))
    }, session = session)
})
