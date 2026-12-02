#!/usr/bin/env python3
import pathlib,re,subprocess,sys
bundle=pathlib.Path(sys.argv[1]).resolve()
frameworks=bundle/'Contents/Frameworks'
for path in bundle.rglob('*'):
    if not path.is_file() or path.is_symlink(): continue
    if 'Mach-O' not in subprocess.check_output(['file','-b',str(path)],text=True): continue
    dependencies=subprocess.check_output(['otool','-L',str(path)],text=True).splitlines()[1:]
    for line in dependencies:
        dep=line.strip().split(' (')[0]
        if not dep.startswith('/opt/'): continue
        match=re.search(r'/([^/]+\.framework/Versions/[^/]+/[^/]+)$',dep)
        relative=match.group(1) if match else pathlib.Path(dep).name
        assert (frameworks/relative).exists(), (str(path),dep)
        new='@executable_path/../Frameworks/'+relative
        subprocess.run(['install_name_tool','-change',dep,new,str(path)],check=True,capture_output=True)
    ids=subprocess.check_output(['otool','-D',str(path)],text=True).splitlines()[1:]
    if ids:
        relative=str(path.relative_to(frameworks)) if path.is_relative_to(frameworks) else path.name
        subprocess.run(['install_name_tool','-id','@executable_path/../Frameworks/'+relative,str(path)],check=True,capture_output=True)
