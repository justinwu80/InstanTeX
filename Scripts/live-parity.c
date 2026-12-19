/* Built against the local TeXpresso checkout by test-live-parity.sh. */
#include "engine_tex.c"
#include <time.h>
#include <zlib.h>

enum { PAGE_COUNT = 12, EDIT_COUNT = 12, MAX_PASSES = 5 };

struct rendering {
  int pages;
  uLong pixels[PAGE_COUNT];
};

static double monotonic_time(void)
{
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return now.tv_sec + now.tv_nsec * 1e-9;
}

static bool aux_matches_previous_pass(struct tex_engine *engine)
{
  fileentry_t *entry;
  for (int index = 0; (entry = filesystem_scan(engine->fs, &index));)
  {
    if (entry->saved.level != FILE_WRITE || !entry->saved.data || is_system_output(entry->path))
      continue;
    if (!entry->edit_data || !entry->edit_data_from_convergence ||
        entry->edit_data->len != entry->saved.data->len ||
        memcmp(entry->edit_data->data, entry->saved.data->data, entry->saved.data->len))
      return false;
  }
  return true;
}

static struct rendering compile(fz_context *ctx, txp_engine *engine)
{
  for (int pass = 0; pass < MAX_PASSES; ++pass)
  {
    double deadline = monotonic_time() + 25.0;
    send(step, engine, ctx, true);
    while (send(get_status, engine) == DOC_RUNNING)
    {
      if (monotonic_time() >= deadline)
        fz_throw(ctx, FZ_ERROR_GENERIC, "TeXpresso did not finish a parity pass within 25 seconds");
      send(step, engine, ctx, false);
    }

    if (!aux_matches_previous_pass((struct tex_engine *)engine))
    {
      send(start_finishing, engine);
      send(finish_convergence, engine, ctx);
      continue;
    }

    struct rendering result = { .pages = send(page_count, engine) };
    if (result.pages <= 0 || result.pages > PAGE_COUNT)
      fz_throw(ctx, FZ_ERROR_GENERIC, "Unexpected page count: %d", result.pages);
    for (int page = 0; page < result.pages; ++page)
    {
      fz_display_list *display = send(render_page, engine, ctx, page);
      fz_pixmap *pix = fz_new_pixmap_from_display_list(ctx, display, fz_scale(0.75f, 0.75f),
                                                      fz_device_gray(ctx), 0);
      uLong sum = crc32(0L, Z_NULL, 0);
      int width = fz_pixmap_width(ctx, pix);
      int height = fz_pixmap_height(ctx, pix);
      unsigned char *sample = fz_pixmap_samples(ctx, pix);
      sum = crc32(sum, (const unsigned char *)&width, sizeof(width));
      sum = crc32(sum, (const unsigned char *)&height, sizeof(height));
      for (int row = 0; row < height; ++row)
      {
        sum = crc32(sum, sample, width);
        sample += fz_pixmap_stride(ctx, pix);
      }
      result.pixels[page] = sum;
      fz_drop_pixmap(ctx, pix);
      fz_drop_display_list(ctx, display);
    }
    return result;
  }
  fz_throw(ctx, FZ_ERROR_GENERIC, "References did not converge within %d passes", MAX_PASSES);
}

static void replace_input(fz_context *ctx, txp_engine *engine, const char *path, const char *text)
{
  fileentry_t *entry = send(find_file, engine, ctx, path);
  size_t size = strlen(text);
  size_t changed = 0;
  fz_buffer *previous = entry->edit_data ? entry->edit_data : entry->fs_data;
  if (previous)
  {
    while (changed < size && changed < previous->len && previous->data[changed] == text[changed])
      ++changed;
    if (changed == size && changed == previous->len)
      return;
  }
  fz_drop_buffer(ctx, entry->edit_data);
  entry->edit_data = fz_new_buffer_from_copied_data(ctx, (const unsigned char *)text, size);
  if (entry->seen >= 0)
    send(notify_file_changes, engine, ctx, entry, (int)changed);
}

static void load_inputs(fz_context *ctx, txp_engine *engine, const char *root, const char *style,
                        char chapters[PAGE_COUNT][512])
{
  replace_input(ctx, engine, "main.tex", root);
  replace_input(ctx, engine, "localstyle.sty", style);
  for (int page = 0; page < PAGE_COUNT; ++page)
  {
    char path[32];
    snprintf(path, sizeof(path), "page%d.tex", page + 1);
    replace_input(ctx, engine, path, chapters[page]);
  }
}

static txp_engine *new_engine(fz_context *ctx, const char *binary, bool texlive)
{
  dvi_reshooks hooks = texlive ? dvi_texlive_hooks(ctx, ".") : dvi_tectonic_hooks(ctx, ".");
  return txp_create_tex_engine(ctx, binary, texlive, true, "", "main.tex", hooks);
}

static void chapter_text(char *text, size_t size, int page, unsigned value)
{
  snprintf(text, size,
    "\\section{Chapter %d}\\label{sec:%d}\n"
    "Revision %u. \\marker{} with cross-reference \\ref{sec:12}.\n"
    "\\begin{equation} E = %u + x \\end{equation}\n"
    "\\newpage\n", page, page, value, value);
}

int main(int argc, char **argv)
{
  if (argc != 3)
  {
    fprintf(stderr, "Usage: live-parity /path/to/texpresso-xetex texlive|tectonic\n");
    return 2;
  }
  const bool texlive = strcmp(argv[2], "texlive") == 0;
  fz_context *ctx = fz_new_context(NULL, NULL, FZ_STORE_DEFAULT);
  if (!ctx)
    return 2;
  fz_register_document_handlers(ctx);
  editor_set_protocol(EDITOR_JSON);

  char root[2048] = "\\documentclass[11pt]{article}\n"
                    "\\usepackage{localstyle}\n"
                    "\\newcommand{\\rootMarker}{Original}\n"
                    "\\begin{document}\n";
  for (int page = 1; page <= PAGE_COUNT; ++page)
  {
    size_t length = strlen(root);
    snprintf(root + length, sizeof(root) - length, "\\input{page%d.tex}\n", page);
  }
  strcat(root, "\\end{document}\n");
  char style[256] = "\\ProvidesPackage{localstyle}\n\\newcommand{\\marker}{Warm \\rootMarker}\n";
  char chapters[PAGE_COUNT][512];
  for (int index = 0; index < PAGE_COUNT; ++index)
    chapter_text(chapters[index], sizeof(chapters[index]), index + 1, 1);

  txp_engine *warm = new_engine(ctx, argv[1], texlive);
  load_inputs(ctx, warm, root, style, chapters);
  struct rendering previous = compile(ctx, warm);
  unsigned random = 42;
  for (int edit = 0; edit < EDIT_COUNT; ++edit)
  {
    // A fixed seed makes failures exactly reproducible.
    random = random * 1664525u + 1013904223u;
    int index = edit == 0 ? PAGE_COUNT - 1 : (int)(random % PAGE_COUNT);
    if (edit == 3)
    {
      char *marker = strstr(root, "Original");
      memcpy(marker, "Modified", strlen("Original"));
    }
    else if (edit == 7)
      strcpy(style, "\\ProvidesPackage{localstyle}\n\\newcommand{\\marker}{Changed package \\rootMarker}\n");
    else
      chapter_text(chapters[index], sizeof(chapters[index]), index + 1, random % 10000 + 2);

    send(begin_changes, warm, ctx);
    load_inputs(ctx, warm, root, style, chapters);
    bool changed = send(end_changes, warm, ctx);
    if (!changed)
      fz_throw(ctx, FZ_ERROR_GENERIC, "Edit %d did not invalidate any compiled input", edit + 1);
    int kept_pages = send(page_count, warm);
    double start = monotonic_time();
    struct rendering incremental = compile(ctx, warm);
    double warm_ms = (monotonic_time() - start) * 1000.0;

    txp_engine *cold = new_engine(ctx, argv[1], texlive);
    load_inputs(ctx, cold, root, style, chapters);
    start = monotonic_time();
    struct rendering clean = compile(ctx, cold);
    double cold_ms = (monotonic_time() - start) * 1000.0;
    send(destroy, cold, ctx);

    if (incremental.pages != PAGE_COUNT || incremental.pages != clean.pages ||
        memcmp(incremental.pixels, clean.pixels, clean.pages * sizeof(uLong)) != 0 ||
        memcmp(incremental.pixels, previous.pixels, clean.pages * sizeof(uLong)) == 0)
      fz_throw(ctx, FZ_ERROR_GENERIC, "Live/cold page parity failed or edit %d had no visible effect", edit + 1);
    fprintf(stderr, "Edit %2d matched %d pages, reused %2d. Warm %.0f ms, cold %.0f ms.\n",
            edit + 1, clean.pages, kept_pages, warm_ms, cold_ms);
    previous = incremental;
  }
  send(destroy, warm, ctx);
  fz_drop_context(ctx);
  fprintf(stderr, "Parity passed for %d edits, including the preamble and a local package.\n", EDIT_COUNT);
  return 0;
}
