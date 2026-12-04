# Parse-only R source review. No source expression is evaluated.
# Deliberately bounded first slice: explicit base constructors, direct
# column access, and known base data masks with static complete schemas.
glassmacs_review <- function(lines) {
  if (sum(nchar(lines, type="bytes")) > 200000L ||
      any(nchar(lines, type="bytes") != nchar(lines, type="chars")) ||
      any(grepl("\t", lines, fixed=TRUE))) return(character())
  parsed <- tryCatch(parse(text=lines, keep.source=TRUE),
                     error=function(e) NULL)
  if (is.null(parsed)) return(character())
  pd <- getParseData(parsed)
  if (is.null(pd) || nrow(pd) > 30000L) return(character())
  children <- split(seq_len(nrow(pd)), pd$parent)
  kids <- function(i) {
    k <- children[[as.character(pd$id[i])]]
    if (is.null(k)) return(integer())
    k[order(pd$line1[k], pd$col1[k], pd$line2[k], pd$col2[k])]
  }
  exprs <- function(k) k[pd$token[k] == "expr"]
  leaf <- function(i) {
    while (length(i)==1L && pd$token[i]=="expr") i <- kids(i)
    if (length(i)==1L) i else integer()
  }
  sym <- function(i) {
    j <- leaf(i)
    if (length(j)==1L && pd$token[j] %in% c("SYMBOL") &&
        grepl("^[A-Za-z.][A-Za-z0-9._]*$", pd$text[j]))
      pd$text[j] else NULL
  }
  # Function identity must be explicit: never infer a bare masked function.
  callee <- function(i) {
    k <- kids(i)
    if (length(k)==1L && pd$token[k]=="expr") k <- kids(k)
    if (length(k)==3L && pd$token[k[2L]]=="NS_GET" &&
        all(pd$terminal[k])) return(paste0(pd$text[k],collapse=""))
    NULL
  }
  call_info <- function(i) {
    k <- kids(i)
    if (length(k)<3L || pd$token[k[2L]]!="'('" ||
        tail(pd$token[k],1L)!="')'") return(NULL)
    name <- callee(k[1L])
    if (is.null(name)) return(NULL)
    list(name=name, args=if (length(k)>3L) k[seq.int(3L,length(k)-1L)] else integer())
  }
  schema <- function(i) {
    info <- call_info(i)
    if (is.null(info) || !info$name %in%
        c("base::data.frame","tibble::tibble","data.table::data.table"))
      return(NULL)
    k <- info$args
    # Only named, scalar literal columns; no splicing, recycling, options
    # or dynamic names. This deliberately trades coverage for certainty.
    if (!length(k)) return(NULL)
    groups <- split(k[pd$text[k]!=","], cumsum(pd$text[k]==",")[pd$text[k]!=","])
    cols <- character()
    for (g in groups) {
      if (length(g)!=3L || pd$token[g[1L]]!="SYMBOL_SUB" ||
          pd$text[g[2L]]!="=" || pd$token[g[3L]]!="expr") return(NULL)
      name <- pd$text[g[1L]]
      val <- leaf(g[3L])
      if (!grepl("^[A-Za-z.][A-Za-z0-9._]*$",name) ||
          name %in% c("row.names","check.rows","check.names","fix.empty.names",
                      "stringsAsFactors","optional","keep.rownames",".rows",
                      ".name_repair","key") ||
          length(val)!=1L || !pd$token[val] %in% c("NUM_CONST","STR_CONST"))
        return(NULL)
      cols <- c(cols,name)
    }
    if (anyDuplicated(cols)) return(NULL)
    cols
  }
  schemas <- list()
  out <- character()
  emit <- function(i, cols, scope, dataset=NULL) {
    j <- leaf(i)
    name <- sym(i)
    if (is.null(name) || (is.null(cols) && is.null(dataset)) || length(j)!=1L ||
        pd$line1[j]!=pd$line2[j]) return(invisible(NULL))
    out <<- c(out,paste(pd$line1[j],pd$col1[j],pd$col2[j],
                         name,scope,if(length(cols)) paste(cols,collapse=",") else "-",
                         if(is.null(dataset)) "-" else dataset,sep="\t"))
  }
  walk <- function(i, cols=NULL, depth=0L, dataset=NULL) {
    if (depth>50L) return(invisible(NULL))
    if (!is.null(sym(i))) {
      if (!is.null(cols) || !is.null(dataset))
        emit(i,cols,"column-first",dataset)
      return(invisible(NULL))
    }
    k <- kids(i)
    if (length(k)==3L && pd$text[k[2L]]=="$") {
      dataset <- sym(k[1L])
      if (!is.null(dataset))
        emit(k[3L],schemas[[dataset]],"column-only",dataset)
      return(invisible(NULL))
    }
    info <- call_info(i)
    if (!is.null(info) && info$name %in% c("base::with","base::subset",
                                          "base::within","base::transform")) {
      a <- info$args
      # Support exactly two positional arguments. No mutation or assignment
      # inside the mask is inferred, and unknown evaluation forms abstain.
      if (length(a)==3L && pd$text[a[2L]]==",") {
        target <- sym(a[1L])
        if (!is.null(target))
          walk(a[3L],schemas[[target]],depth+1L,target)
      }
      return(invisible(NULL))
    }
    # A namespaced, known data-mask call with two positional arguments.
    # Bare names are excluded because the caller might be masked.
    if (!is.null(info) && info$name %in%
        c("dplyr::filter","dplyr::group_by","dplyr::arrange") &&
        length(info$args)==3L && pd$text[info$args[2L]]==",") {
      target <- sym(info$args[1L])
      if (!is.null(target))
        walk(info$args[3L],schemas[[target]],depth+1L,target)
      return(invisible(NULL))
    }
    # One named transformation is resolvable against its input data mask.
    # Its left-hand side defines a new column and must never be reviewed as
    # an unresolved reference. Multiple sequential definitions abstain.
    if (!is.null(info) && info$name %in%
        c("dplyr::mutate","dplyr::summarise","base::transform") &&
        length(info$args)==5L &&
        pd$text[info$args[2L]]=="," &&
        pd$token[info$args[3L]]=="SYMBOL_SUB" &&
        pd$text[info$args[4L]]=="=") {
      target <- sym(info$args[1L])
      if (!is.null(target))
        walk(info$args[5L],schemas[[target]],depth+1L,target)
      return(invisible(NULL))
    }
    # A formula is a data mask only when a known namespaced model
    # function supplies a literal, directly named data argument.
    if (!is.null(info) && info$name %in%
        c("stats::lm","stats::glm") &&
        length(info$args)==5L && pd$text[info$args[2L]]=="," &&
        pd$text[info$args[3L]]=="data" &&
        pd$text[info$args[4L]]=="=") {
      target <- sym(info$args[5L])
      if (!is.null(target)) {
        formula <- kids(info$args[1L])
        if (length(formula)==3L && pd$text[formula[2L]]=="~")
          walk(info$args[1L],schemas[[target]],depth+1L,target)
      }
      return(invisible(NULL))
    }
    # Known ordinary arithmetic/comparison syntax only. No arbitrary calls,
    # formulas, quotation, indexing, assignments or nested data masks.
    if (length(k)==3L && pd$text[k[2L]] %in%
        c("+","-","*","/","^","<",">","<=",">=","==","!=","&","|","~")) {
      walk(k[1L],cols,depth+1L,dataset)
      walk(k[3L],cols,depth+1L,dataset)
    } else if (!is.null(info) && info$name %in%
               c("base::mean","base::sum","base::length","base::is.na") &&
               length(info$args)==1L) {
      walk(info$args[1L],cols,depth+1L,dataset)
    }
    invisible(NULL)
  }
  roots <- which(pd$parent==0L & pd$token=="expr")
  roots <- roots[order(pd$line1[roots],pd$col1[roots])]
  for (i in roots) {
    k <- kids(i)
    if (length(k)==3L && pd$text[k[2L]] %in% c("<-","=")) {
      name <- sym(k[1L])
      if (!is.null(name)) {
        walk(k[3L])
        # Unknown RHS may mutate any existing dataset: invalidate all.
        new <- schema(k[3L])
        schemas <- list()
        if (!is.null(new)) schemas[[name]] <- new
        next
      }
    }
    walk(i)
    # Any arbitrary top-level expression could change a dataset. The first
    # review after a constructor is supported; subsequent evidence is not
    # assumed unless a new constructor establishes a complete schema.
    schemas <- list()
  }
  unique(out)
}

if (sys.nframe()==0L) {
  lines <- readLines(file("stdin"),warn=FALSE)
  rows <- glassmacs_review(lines)
  if(length(rows)) writeLines(rows)
}
