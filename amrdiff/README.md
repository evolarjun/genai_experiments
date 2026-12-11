# AMRdiff

A diff program for AMRFinderPlus results to highlight column differences and
row differences so they are easier to understand.


## Usage

```bash
./amrdiff.pl [options] <file1> <file2>
```

### Options

- `-C, --context <N>`: Number of context lines around differences (default: `2`). Use `-C -1` to show all lines.
- `-y, --side-by-side`: Display differences side-by-side (like `vimdiff`).
- `-t, --tab, --tsv`: Output tab-delimited format without column padding.
- `-I, --ignore-column <columns>`: Comma-delimited list of column names or 1-based indices to ignore differences in (repeatable).
- `--html`: Output standalone HTML instead of terminal ANSI colors.
- `--no-color`: Disable ANSI escape colors.
- `-h, --help`: Show help message.

### Examples

```bash
# Stacked view (default) piped into less
./amrdiff.pl test_data/GCA_006131345.1.amrfinder_old test_data/GCA_006131345.1.amrfinder_new | less -RS

# Ignore differences in specific columns by name or 1-based index
./amrdiff.pl -I "Start,Stop,Target length" file1.tsv file2.tsv
./amrdiff.pl -I 3,4 file1.tsv file2.tsv

# Side-by-side view
./amrdiff.pl -y test_data/GCA_006131345.1.amrfinder_old test_data/GCA_006131345.1.amrfinder_new | less -RS

# Export HTML diff
./amrdiff.pl --html test_data/GCA_006131345.1.amrfinder_old test_data/GCA_006131345.1.amrfinder_new > diff.html
```

## Interactive Wrapper (`cdiff`)

`cdiff` is a wrapper script that forwards all options and arguments to `amrdiff.pl`.

### Installing to `~/bin`

`cdiff` resolves `amrdiff.pl` relative to its own real path, so you can install it via symlink:

```bash
ln -s /path/to/amrdiff/cdiff ~/bin/cdiff
```

### Usage

```bash
cdiff [options] <file1> <file2>

# Example
cdiff old.tsv new.tsv
```

- When `stdout` is a terminal, `cdiff` runs `amrdiff.pl` first and pipes the output to `less -SR` only if `amrdiff.pl` succeeds (exits `0`). If `amrdiff.pl` fails, `less` is skipped so `stderr` errors remain visible and the nonzero exit code is preserved.
- When `stdout` is piped or redirected, `cdiff` passes output straight through without `less`.

## Running Tests

Run the regression test suite using `prove` or directly with `perl`:

```bash
prove
# or verbose:
prove -v t/amrdiff.t
```

