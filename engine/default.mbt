// Default built-in suffixes, rules, and variables for Unix (port of default.c).

///|
/// C: default_suffixes in default.c (Unix)
pub let default_suffixes : String = ".out .a .ln .o .c .cc .C .cpp .p .f .F .m .r .y .l .ym .yl .s .S .mod .sym .def .h .info .dvi .tex .texinfo .texi .txinfo .w .ch .web .sh .elc .el"

///|
/// C: default_pattern_rules in default.c (Unix)
pub let default_pattern_rules : FixedArray[Pspec] = [
  { target: "(%)", dep: "%", commands: "$(AR) $(ARFLAGS) $@ $<", },
  { target: "%.out", dep: "%", commands: "@rm -f $@ \n cp $< $@", },
  { target: "%.c", dep: "%.w %.ch", commands: "$(CTANGLE) $^ $@", },
  { target: "%.tex", dep: "%.w %.ch", commands: "$(CWEAVE) $^ $@", },
]

///|
/// C: default_terminal_rules in default.c (Unix)
pub let default_terminal_rules : FixedArray[Pspec] = [
  { target: "%", dep: "%,v", commands: "$(CHECKOUT,v)", },
  { target: "%", dep: "RCS/%,v", commands: "$(CHECKOUT,v)", },
  { target: "%", dep: "RCS/%", commands: "$(CHECKOUT,v)", },
  {
    target: "%",
    dep: "s.%",
    commands: "$(GET) $(GFLAGS) $(SCCS_OUTPUT_OPTION) $<",
  },
  {
    target: "%",
    dep: "SCCS/s.%",
    commands: "$(GET) $(GFLAGS) $(SCCS_OUTPUT_OPTION) $<",
  },
]

///|
/// C: default_suffix_rules in default.c (Unix)
pub let default_suffix_rules : FixedArray[(String, String)] = [
  (".o", "$(LINK.o) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".s", "$(LINK.s) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".S", "$(LINK.S) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".c", "$(LINK.c) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".cc", "$(LINK.cc) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".C", "$(LINK.C) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".cpp", "$(LINK.cpp) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".f", "$(LINK.f) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".m", "$(LINK.m) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".p", "$(LINK.p) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".F", "$(LINK.F) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".r", "$(LINK.r) $^ $(LOADLIBES) $(LDLIBS) -o $@"),
  (".mod", "$(COMPILE.mod) -o $@ -e $@ $^"),
  (".def.sym", "$(COMPILE.def) -o $@ $<"),
  (".sh", "cat $< >$@ \n chmod a+x $@"),
  (".s.o", "$(COMPILE.s) -o $@ $<"),
  (".S.o", "$(COMPILE.S) -o $@ $<"),
  (".c.o", "$(COMPILE.c) $(OUTPUT_OPTION) $<"),
  (".cc.o", "$(COMPILE.cc) $(OUTPUT_OPTION) $<"),
  (".C.o", "$(COMPILE.C) $(OUTPUT_OPTION) $<"),
  (".cpp.o", "$(COMPILE.cpp) $(OUTPUT_OPTION) $<"),
  (".f.o", "$(COMPILE.f) $(OUTPUT_OPTION) $<"),
  (".m.o", "$(COMPILE.m) $(OUTPUT_OPTION) $<"),
  (".p.o", "$(COMPILE.p) $(OUTPUT_OPTION) $<"),
  (".F.o", "$(COMPILE.F) $(OUTPUT_OPTION) $<"),
  (".r.o", "$(COMPILE.r) $(OUTPUT_OPTION) $<"),
  (".mod.o", "$(COMPILE.mod) -o $@ $<"),
  (".c.ln", "$(LINT.c) -C$* $<"),
  (".y.ln", "$(YACC.y) $< \n $(LINT.c) -C$* y.tab.c \n $(RM) y.tab.c"),
  (
    ".l.ln", "@$(RM) $*.c\n $(LEX.l) $< > $*.c\n$(LINT.c) -i $*.c -o $@\n $(RM) $*.c",
  ),
  (".y.c", "$(YACC.y) $< \n mv -f y.tab.c $@"),
  (".l.c", "@$(RM) $@ \n $(LEX.l) $< > $@"),
  (".ym.m", "$(YACC.m) $< \n mv -f y.tab.c $@"),
  (".lm.m", "@$(RM) $@ \n $(LEX.m) $< > $@"),
  (".F.f", "$(PREPROCESS.F) $(OUTPUT_OPTION) $<"),
  (".r.f", "$(PREPROCESS.r) $(OUTPUT_OPTION) $<"),
  (".l.r", "$(LEX.l) $< > $@ \n mv -f lex.yy.r $@"),
  (".S.s", "$(PREPROCESS.S) $< > $@"),
  (".texinfo.info", "$(MAKEINFO) $(MAKEINFO_FLAGS) $< -o $@"),
  (".texi.info", "$(MAKEINFO) $(MAKEINFO_FLAGS) $< -o $@"),
  (".txinfo.info", "$(MAKEINFO) $(MAKEINFO_FLAGS) $< -o $@"),
  (".tex.dvi", "$(TEX) $<"),
  (".texinfo.dvi", "$(TEXI2DVI) $(TEXI2DVI_FLAGS) $<"),
  (".texi.dvi", "$(TEXI2DVI) $(TEXI2DVI_FLAGS) $<"),
  (".txinfo.dvi", "$(TEXI2DVI) $(TEXI2DVI_FLAGS) $<"),
  (".w.c", "$(CTANGLE) $< - $@"),
  (".web.p", "$(TANGLE) $<"),
  (".w.tex", "$(CWEAVE) $< - $@"),
  (".web.tex", "$(WEAVE) $<"),
]

///|
/// C: default_variables in default.c (Unix)
pub let default_variables : FixedArray[(String, String)] = [
  ("AR", "ar"),
  ("ARFLAGS", "-rv"),
  ("AS", "as"),
  ("CC", "cc"),
  ("OBJC", "cc"),
  ("CXX", "g++"),
  ("CHECKOUT,v", "+$(if $(wildcard $@),,$(CO) $(COFLAGS) $< $@)"),
  ("CO", "co"),
  ("COFLAGS", ""),
  ("CPP", "$(CC) -E"),
  ("FC", "f77"),
  ("F77", "$(FC)"),
  ("F77FLAGS", "$(FFLAGS)"),
  ("GET", "get"),
  ("LD", "ld"),
  ("LEX", "lex"),
  ("LINT", "lint"),
  ("M2C", "m2c"),
  ("PC", "pc"),
  ("YACC", "yacc"),
  ("MAKEINFO", "makeinfo"),
  ("TEX", "tex"),
  ("TEXI2DVI", "texi2dvi"),
  ("WEAVE", "weave"),
  ("CWEAVE", "cweave"),
  ("TANGLE", "tangle"),
  ("CTANGLE", "ctangle"),
  ("RM", "rm -f"),
  ("LINK.o", "$(CC) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.c", "$(CC) $(CFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.c", "$(CC) $(CFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.m", "$(OBJC) $(OBJCFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.m", "$(OBJC) $(OBJCFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.cc", "$(CXX) $(CXXFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -c"),
  ("COMPILE.C", "$(COMPILE.cc)"),
  ("COMPILE.cpp", "$(COMPILE.cc)"),
  ("LINK.cc", "$(CXX) $(CXXFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("LINK.C", "$(LINK.cc)"),
  ("LINK.cpp", "$(LINK.cc)"),
  ("YACC.y", "$(YACC) $(YFLAGS)"),
  ("LEX.l", "$(LEX) $(LFLAGS) -t"),
  ("YACC.m", "$(YACC) $(YFLAGS)"),
  ("LEX.m", "$(LEX) $(LFLAGS) -t"),
  ("COMPILE.f", "$(FC) $(FFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.f", "$(FC) $(FFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.F", "$(FC) $(FFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.F", "$(FC) $(FFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.r", "$(FC) $(FFLAGS) $(RFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.r", "$(FC) $(FFLAGS) $(RFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.def", "$(M2C) $(M2FLAGS) $(DEFFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.mod", "$(M2C) $(M2FLAGS) $(MODFLAGS) $(TARGET_ARCH)"),
  ("COMPILE.p", "$(PC) $(PFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -c"),
  ("LINK.p", "$(PC) $(PFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_ARCH)"),
  ("LINK.s", "$(CC) $(ASFLAGS) $(LDFLAGS) $(TARGET_MACH)"),
  ("COMPILE.s", "$(AS) $(ASFLAGS) $(TARGET_MACH)"),
  ("LINK.S", "$(CC) $(ASFLAGS) $(CPPFLAGS) $(LDFLAGS) $(TARGET_MACH)"),
  ("COMPILE.S", "$(CC) $(ASFLAGS) $(CPPFLAGS) $(TARGET_MACH) -c"),
  ("PREPROCESS.S", "$(CPP) $(CPPFLAGS)"),
  ("PREPROCESS.F", "$(FC) $(FFLAGS) $(CPPFLAGS) $(TARGET_ARCH) -F"),
  ("PREPROCESS.r", "$(FC) $(FFLAGS) $(RFLAGS) $(TARGET_ARCH) -F"),
  ("LINT.c", "$(LINT) $(LINTFLAGS) $(CPPFLAGS) $(TARGET_ARCH)"),
  ("OUTPUT_OPTION", "-o $@"),
  (GNUMAKEFLAGS_NAME, ""),
]

///|
/// C: set_default_suffixes() in default.c
pub async fn set_default_suffixes() -> Unit {
  let sf = enter_file(".SUFFIXES")
  sf.builtin = true
  suffix_file.val = Some(sf)

  if no_builtin_rules_flag.val {
    let _ = define_variable("SUFFIXES", "", ODefault, false)
  } else {
    let (seq, _) = parse_file_seq_deps(
      default_suffixes,
      0,
      MAP_NUL,
      None,
      PARSEFS_NONE,
    )
    sf.deps = enter_prereqs(seq, None)
    sf.deps_tail = None
    let mut d = sf.deps
    while d is Some(dep) {
      match dep.file {
        Some(f) => f.builtin = true
        None => ()
      }
      d = dep.next
    }
    let _ = define_variable("SUFFIXES", default_suffixes, ODefault, false)
  }
}

///|
/// C: install_default_suffix_rules() in default.c
pub fn install_default_suffix_rules() -> Unit {
  if no_builtin_rules_flag.val {
    return
  }
  for pair in default_suffix_rules {
    let (name, cmd_text) = pair
    let f = enter_file(name)
    if f.cmds is None {
      file_set_cmds(
        f,
        Some(
          Commands::new(
            Floc::new(None, 0UL),
            cmd_text,
            recipe_prefix=RECIPEPREFIX_DEFAULT,
          ),
        ),
      )
      f.builtin = true
    }
  }
}

///|
/// C: install_default_implicit_rules() in default.c
pub async fn install_default_implicit_rules() -> Unit {
  if no_builtin_rules_flag.val {
    return
  }
  for p in default_pattern_rules {
    install_pattern_rule(p, false)
  }
  for p in default_terminal_rules {
    install_pattern_rule(p, true)
  }
}

///|
/// C: define_default_variables() in default.c
pub async fn define_default_variables() -> Unit {
  if no_builtin_variables_flag.val {
    return
  }
  for pair in default_variables {
    let (name, val) = pair
    let _ = define_variable(name, val, ODefault, true)
  }
  let libpatterns = match @async.platform {
    MacOS => "lib%.dylib lib%.a"
    _ => "lib%.so lib%.a"
  }
  let _ = define_variable(".LIBPATTERNS", libpatterns, ODefault, true)
}

///|
/// C: undefine_default_variables() in default.c
pub async fn undefine_default_variables() -> Unit {
  for pair in default_variables {
    let (name, _) = pair
    undefine_variable_global(None, name, ODefault)
  }
  undefine_variable_global(None, ".LIBPATTERNS", ODefault)
}
