// Unit tests for all built-in functions (function.mbt) and dir/globbing (dir.mbt).

///|
async test "function: string manipulation family" {
  @engine.reset_globals()
  // subst
  assert_eq(
    @engine.expand_string("$(subst ee,EE,feet on the street)"),
    "fEEt on the strEEt",
  )
  assert_eq(@engine.expand_string("$(subst ,X,abc)"), "abcX")

  // patsubst
  assert_eq(
    @engine.expand_string("$(patsubst %.c,%.o,x.c.c bar.c)"),
    "x.c.o bar.o",
  )
  assert_eq(
    @engine.expand_string("$(patsubst foo,bar,foo foobar foo)"),
    "bar foobar bar",
  )
  assert_eq(@engine.expand_string("$(patsubst a%,,a1 b a2)"), "b")
  assert_eq(@engine.expand_string("$(patsubst a%,%,a b)"), " b")
  assert_eq(
    @engine.expand_string("$(patsubst %.c,obj/%.o,  a.c   b.c  )"),
    "obj/a.o obj/b.o",
  )

  // strip
  assert_eq(@engine.expand_string("$(strip   a   b\t\tc  )"), "a b c")
  assert_eq(@engine.expand_string("$(strip    )"), "")

  // findstring
  assert_eq(@engine.expand_string("$(findstring a,a b c)"), "a")
  assert_eq(@engine.expand_string("$(findstring a,b c)"), "")

  // filter / filter-out
  assert_eq(
    @engine.expand_string("$(filter %.c %.s,foo.c bar.c baz.s ugh.h)"),
    "foo.c bar.c baz.s",
  )
  assert_eq(
    @engine.expand_string(
      "$(filter-out main1.o main2.o,main1.o foo.o main2.o bar.o)",
    ),
    "foo.o bar.o",
  )
  assert_eq(@engine.expand_string("$(filter-out %.h,a.c b.h c.c)"), "a.c c.c")

  // sort (sorts lexicographically and deduplicates)
  assert_eq(
    @engine.expand_string("$(sort foo bar lose foo bar)"),
    "bar foo lose",
  )
  assert_eq(@engine.expand_string("$(sort   )"), "")

  // word / wordlist / words / firstword / lastword
  assert_eq(@engine.expand_string("$(word 2, foo bar baz)"), "bar")
  assert_eq(@engine.expand_string("$(word 5, foo bar baz)"), "")
  assert_eq(
    @engine.expand_string("$(wordlist 2, 3, foo   bar   baz   qux)"),
    "bar   baz",
  )
  assert_eq(@engine.expand_string("$(wordlist 3, 2, foo bar baz)"), "")
  assert_eq(@engine.expand_string("$(words foo bar baz)"), "3")
  assert_eq(@engine.expand_string("$(words   )"), "0")
  assert_eq(@engine.expand_string("$(firstword foo bar baz)"), "foo")
  assert_eq(@engine.expand_string("$(lastword foo bar baz)"), "baz")
}

///|
async test "function: word/wordlist error diagnostics" {
  @engine.reset_globals()
  let mut caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(word 0, a b)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err1) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    err1.contains("first argument to 'word' function must be greater than 0"),
  )

  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(word abc, a b)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err2) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(err2.contains("invalid first argument to 'word' function: 'abc'"))

  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(wordlist 0, 2, a b)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err3) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    err3.contains("invalid first argument to 'wordlist' function: '0'"),
  )
}

///|
async test "function: filename manipulation family" {
  @engine.reset_globals()
  assert_eq(@engine.expand_string("$(dir src/foo.c hacks /root)"), "src/ ./ /")
  assert_eq(
    @engine.expand_string("$(notdir src/foo.c hacks /a/b/)"),
    "foo.c hacks ",
  )
  assert_eq(
    @engine.expand_string("$(suffix src/foo.c src-1.0/bar.c hacks)"),
    ".c .c",
  )
  assert_eq(
    @engine.expand_string("$(basename src/foo.c src-1.0/bar hacks)"),
    "src/foo src-1.0/bar hacks",
  )
  assert_eq(@engine.expand_string("$(addsuffix .c,foo bar)"), "foo.c bar.c")
  assert_eq(
    @engine.expand_string("$(addprefix src/,foo bar)"),
    "src/foo src/bar",
  )
  assert_eq(@engine.expand_string("$(join a b,.c .o)"), "a.c b.o")
  assert_eq(@engine.expand_string("$(join a b c,.c .o)"), "a.c b.o c")
  assert_eq(@engine.expand_string("$(join a,.c .o)"), "a.c .o")

  // abspath
  @engine.starting_directory.val = Some("/work/proj")
  assert_eq(
    @engine.expand_string("$(abspath foo ./bar/../baz /a//b/./c/ /../..)"),
    "/work/proj/foo /work/proj/baz /a/b/c /",
  )
}

///|
async test "function: conditionals (if, or, and, intcmp)" {
  @engine.reset_globals()
  // if (short-circuiting: untaken branch is not expanded!)
  assert_eq(
    @engine.expand_string("$(if  yes ,true_val,$(error boom))"),
    "true_val",
  )
  assert_eq(
    @engine.expand_string("$(if   ,$(error boom),false_val)"),
    "false_val",
  )
  assert_eq(@engine.expand_string("$(if ,only_true)"), "")

  // or (short-circuiting)
  assert_eq(@engine.expand_string("$(or ,  ,first,$(error boom))"), "first")
  assert_eq(@engine.expand_string("$(or ,  ,)"), "")

  // and (short-circuiting)
  assert_eq(@engine.expand_string("$(and a,b,c)"), "c")
  assert_eq(@engine.expand_string("$(and a, ,$(error boom))"), "")

  // intcmp (2, 3, 4, 5 args + negative + huge arbitrary precision)
  assert_eq(@engine.expand_string("$(intcmp 1,2,lt,eq,gt)"), "lt")
  assert_eq(@engine.expand_string("$(intcmp 2,2,lt,eq,gt)"), "eq")
  assert_eq(@engine.expand_string("$(intcmp 3,2,lt,eq,gt)"), "gt")
  assert_eq(@engine.expand_string("$(intcmp 3,2,lt,ge)"), "ge")
  assert_eq(@engine.expand_string("$(intcmp 3,2,lt)"), "")
  assert_eq(@engine.expand_string("$(intcmp -000, +00)"), "0")
  assert_eq(@engine.expand_string("$(intcmp -0042, -42)"), "-42")
  assert_eq(@engine.expand_string("$(intcmp 1, 2)"), "")
  assert_eq(
    @engine.expand_string(
      "$(intcmp 999999999999999999999999999999,1000000000000000000000000000000,lt,eq,gt)",
    ),
    "lt",
  )
  assert_eq(@engine.expand_string("$(intcmp -10,-2,lt,eq,gt)"), "lt")
  // Short-circuiting on untaken branches
  assert_eq(
    @engine.expand_string("$(intcmp 1,2,ok,$(error no),$(error no))"),
    "ok",
  )
}

///|
async test "function: foreach, let, call, value, eval, origin, flavor" {
  @engine.reset_globals()
  // foreach + scope isolation
  let _ = @engine.try_variable_definition(
    None,
    "x = outer",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(foreach x,a b c,[$(x)])"), "[a] [b] [c]")
  assert_eq(@engine.expand_string("$(x)"), "outer")
  assert_eq(@engine.expand_string("$(foreach x,,[$(x)])"), "")

  // let (multi-var binding, remainder in last var, fewer words than vars)
  assert_eq(
    @engine.expand_string("$(let a b c,1 2 3 4 5,$(a)|$(b)|$(c))"),
    "1|2|3 4 5",
  )
  assert_eq(
    @engine.expand_string("$(let a b c,only1,$(a)|$(b)|$(c))"),
    "only1||",
  )
  assert_eq(@engine.expand_string("$(origin a)"), "undefined")

  // call: user-defined, builtin, nested arg hiding, recursion
  let _ = @engine.try_variable_definition(
    None,
    "reverse = $(2) $(1)",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(call reverse,a,b)"), "b a")
  // Calling builtin via $(call ...)
  assert_eq(@engine.expand_string("$(call subst,a,A,banana)"), "bAnAnA")
  // Nested call hides outer $2 when inner call passes only 1 arg
  let _ = @engine.try_variable_definition(
    None,
    "inner = [$(1):$(2)]",
    @engine.OFile,
    @engine.SGlobal,
  )
  let _ = @engine.try_variable_definition(
    None,
    "outer = $(call inner,$(1))-$(2)",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(call outer,X,Y)"), "[X:]-Y")
  // Recursive call (factorial-like list reversal using let + call)
  let _ = @engine.try_variable_definition(
    None,
    "rev = $(if $(1),$(call rev,$(wordlist 2,$(words $(1)),$(1))) $(firstword $(1)))",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(strip $(call rev,1 2 3 4))"), "4 3 2 1")

  // value (unexpanded, no undefined warning)
  let _ = @engine.try_variable_definition(
    None,
    "RAW = $(FOO)",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(value RAW)"), "$(FOO)")
  assert_eq(@engine.expand_string("$(value NO_SUCH_VAR)"), "")

  // eval hook
  let eval_seen : Array[String] = []
  @engine.eval_buffer_hook.val = Some(fn(buf, _floc) { eval_seen.push(buf) })
  assert_eq(@engine.expand_string("$(eval X = 123)"), "")
  assert_eq(eval_seen, ["X = 123"])

  // $(dir) vs $(dir ) : without space it's a variable ref!
  let _ = @engine.try_variable_definition(
    None,
    "dir = mydirvar",
    @engine.OFile,
    @engine.SGlobal,
  )
  assert_eq(@engine.expand_string("$(dir)"), "mydirvar")
  assert_eq(@engine.expand_string("$(dir foo/bar)"), "foo/")

  // guile (not registered, acts as variable ref like GNU Make without Guile)
  assert_eq(@engine.guile_gmake_setup(None), 1)
  @engine.start_output_capture()
  assert_eq(@engine.expand_string("$(guile (+ 1 2))"), ")")
  let (_, guile_err) = @engine.stop_output_capture()
  assert_eq(
    guile_err, "make: warning: invalid variable reference 'guile (+ 1 2'\n",
  )
}

///|
async test "function: info, warning, error, syntax errors" {
  @engine.reset_globals()
  @engine.reading_file.val = Some(@engine.Floc::new(Some("Demo.mk"), 4UL))
  @engine.start_output_capture()
  assert_eq(@engine.expand_string("$(info hello info)"), "")
  assert_eq(@engine.expand_string("$(warning watch out)"), "")
  let mut caught = false
  try {
    let _ = @engine.expand_string("$(error stop now)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (out, err_out) = @engine.stop_output_capture()
  assert_true(caught)
  assert_eq(out, "hello info\n")
  assert_eq(err_out, "Demo.mk:4: watch out\nDemo.mk:4: *** stop now.  Stop.\n")

  // Insufficient arguments
  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(subst a,b)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err_args) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    err_args.contains(
      "insufficient number of arguments (2) to function 'subst'",
    ),
  )

  // Unterminated function call
  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(strip a b")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, err_unterm) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    err_unterm.contains("unterminated call to function 'strip': missing ')'"),
  )
}

///|
async test "function: shell, .SHELLSTATUS, env export, and SV 10593" {
  @engine.reset_globals()
  assert_eq(@engine.expand_string("$(.SHELLSTATUS)"), "")
  assert_eq(@engine.expand_string("$(shell echo hi)"), "hi")
  assert_eq(@engine.expand_string("$(.SHELLSTATUS)"), "0")
  assert_eq(@engine.expand_string("$(shell printf 'a\\nb\\n\\n')"), "a b")
  assert_eq(@engine.expand_string("$(shell exit 42)"), "")
  assert_eq(@engine.expand_string("$(.SHELLSTATUS)"), "42")
  // Empty command does nothing
  assert_eq(@engine.expand_string("$(shell   )"), "")
  // Exported variable visible in $(shell)
  let v = @engine.define_variable_global(
    "MY_SH_VAR",
    "from_make",
    @engine.OFile,
    false,
    None,
  )
  v.export_mode = @engine.VExport
  assert_eq(@engine.expand_string("$(shell echo $$MY_SH_VAR)"), "from_make")
  // SV 10593: exported recursive variable referencing $(shell ...) doesn't infinite-loop!
  let v2 = @engine.define_variable_global(
    "HI_REC",
    "$(shell echo ok_rec)",
    @engine.OFile,
    true,
    None,
  )
  v2.export_mode = @engine.VExport
  assert_eq(@engine.expand_string("$(HI_REC)"), "ok_rec")
}

///|
async test "function: file, wildcard, realpath, and dir cache" {
  @engine.reset_globals()
  let base = "_build/wp1_test_sandbox"
  @engine.os_remove_recursive(base)
  @engine.os_create_dir(base)
  defer @engine.os_remove_recursive(base)
  @engine.os_create_dir(base + "/sub")

  // $(file >...) write, append, read, missing file
  assert_eq(@engine.expand_string("$(file >\{base}/a.txt,line1)"), "")
  assert_eq(@engine.expand_string("$(file >>\{base}/a.txt,line2)"), "")
  assert_eq(@engine.expand_string("$(file <\{base}/a.txt)"), "line1\nline2")
  assert_eq(@engine.expand_string("$(file <\{base}/no_such_file.txt)"), "")
  // $(file >...) with no second arg creates empty file
  assert_eq(@engine.expand_string("$(file >\{base}/empty.txt)"), "")
  assert_eq(@engine.expand_string("$(file <\{base}/empty.txt)"), "")

  // Create files for wildcard tests
  let _ = @engine.expand_string("$(file >\{base}/example.1,1)")
  let _ = @engine.expand_string("$(file >\{base}/example.3,3)")
  let _ = @engine.expand_string("$(file >\{base}/example._,_)")
  let _ = @engine.expand_string("$(file >\{base}/example.for,for)")
  let _ = @engine.expand_string("$(file >\{base}/example.two,two)")
  let _ = @engine.expand_string("$(file >\{base}/.hidden,h)")
  let _ = @engine.expand_string("$(file >\{base}/sub/inside.c,c)")

  // Wildcard *, ?, [...], [!...\!], hidden files, trailing slash dirs, literal
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/example.*)"),
    "\{base}/example.1 \{base}/example.3 \{base}/example._ \{base}/example.for \{base}/example.two",
  )
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/example.?)"),
    "\{base}/example.1 \{base}/example.3 \{base}/example._",
  )
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/example.[a-z0-9])"),
    "\{base}/example.1 \{base}/example.3",
  )
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/example.[!A-Za-z_\\!])"),
    "\{base}/example.1 \{base}/example.3",
  )
  // Leading '.' not matched by '*' unless explicit '.'
  assert_false(
    @engine.expand_string("$(wildcard \{base}/*)").contains(".hidden"),
  )
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/.*)"),
    "\{base}/. \{base}/.. \{base}/.hidden",
  )
  // Trailing slash returns only directories
  assert_eq(@engine.expand_string("$(wildcard \{base}/*/)"), "\{base}/sub/")
  // Multi-level glob
  assert_eq(
    @engine.expand_string("$(wildcard \{base}/*/*.c)"),
    "\{base}/sub/inside.c",
  )
  // Non-matching returns empty
  assert_eq(@engine.expand_string("$(wildcard \{base}/nope*.z)"), "")
  // Root directory
  assert_eq(@engine.expand_string("$(wildcard /)"), "/")

  // realpath
  let rp = @engine.expand_string(
    "$(realpath \{base}/a.txt \{base}/missing.txt)",
  )
  assert_true(rp.has_prefix("/"))
  assert_true(rp.has_suffix("/wp1_test_sandbox/a.txt"))
  assert_false(rp.contains("missing.txt"))

  // dir.mbt file_exists_p / file_impossible
  assert_true(@engine.file_exists_p("\{base}/a.txt"))
  assert_false(@engine.file_exists_p("\{base}/nonexistent"))
  @engine.file_impossible("\{base}/ghost")
  assert_true(@engine.file_impossible_p("\{base}/ghost"))

  // Directory cache invalidates when command_count increments (e.g. via $(file >...))
  assert_false(@engine.file_exists_p("\{base}/late.txt"))
  let _ = @engine.expand_string("$(file >\{base}/late.txt,hi)")
  assert_true(@engine.file_exists_p("\{base}/late.txt"))

  // Leading ./ is preserved by $(wildcard)
  assert_eq(
    @engine.expand_string("$(wildcard ./\{base}/late.txt)"),
    "./\{base}/late.txt",
  )
}

///|
async test "function: intcmp, file, and shell error edge cases" {
  @engine.reset_globals()
  // intcmp empty / non-numeric errors
  let mut caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(intcmp  ,1)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, e1) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    e1.contains("non-numeric first argument to 'intcmp' function: empty value"),
  )

  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(intcmp 1,12x)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, e2) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(
    e2.contains("non-numeric second argument to 'intcmp' function: '12x'"),
  )

  // file invalid op / missing filename / too many args
  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(file ?foo)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, e3) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(e3.contains("file: invalid file operation: ?foo"))

  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(file >  ,hello)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, e4) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(e4.contains("file: missing filename"))

  caught = false
  @engine.start_output_capture()
  try {
    let _ = @engine.expand_string("$(file <foo,extra)")
  } catch {
    @engine.MakeExit(2) => caught = true
    err => raise err
  }
  let (_, e5) = @engine.stop_output_capture()
  assert_true(caught)
  assert_true(e5.contains("file: too many arguments"))

  // shell with metacharacters ('#') and missing binary (status 127)
  assert_eq(@engine.expand_string("$(shell echo '#')"), "#")
  @engine.start_output_capture()
  let _ = @engine.expand_string("$(shell ./definitely_missing_cmd_xyz_12345)")
  let (_, sh_err) = @engine.stop_output_capture()
  assert_eq(@engine.expand_string("$(.SHELLSTATUS)"), "127")
  assert_true(sh_err.contains("definitely_missing_cmd_xyz_12345"))
}
