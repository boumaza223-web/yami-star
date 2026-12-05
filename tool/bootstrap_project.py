import json, pathlib, re

source = pathlib.Path('project_source/ai_studio_code.json')
data = json.loads(source.read_text(encoding='utf-8'))
for item in data.get('files', []):
    rel = pathlib.PurePosixPath(item['path'])
    if rel.is_absolute() or '..' in rel.parts:
        raise ValueError(f'Unsafe project path: {rel}')
    target = pathlib.Path(*rel.parts)
    target.parent.mkdir(parents=True, exist_ok=True)
    content = item['content']
    if rel.as_posix() == 'pubspec.yaml':
        content = content.replace('name: yami_clone', 'name: dz_star')
    if rel.as_posix() == 'lib/main.dart':
        content = content.replace("title: 'YamiStar DZ'", "title: 'DZ Star'")
    target.write_text(content, encoding='utf-8')

assets = pathlib.Path('assets/images')
assets.mkdir(parents=True, exist_ok=True)
pubspec = pathlib.Path('pubspec.yaml')
text = pubspec.read_text(encoding='utf-8')
if 'assets/images/' not in text:
    if re.search(r'(?m)^flutter:\s*$', text):
        text = re.sub(r'(?m)^(flutter:\s*)$', r'\1\n  assets:\n    - assets/images/\n', text, count=1)
    else:
        text += '\nflutter:\n  assets:\n    - assets/images/\n'
pubspec.write_text(text, encoding='utf-8')
manifest = pathlib.Path('android/app/src/main/AndroidManifest.xml')
if manifest.exists():
    m = manifest.read_text(encoding='utf-8')
    missing = [p for p in ['android.permission.INTERNET', 'android.permission.RECORD_AUDIO'] if p not in m]
    if missing:
        m = re.sub(r'(<manifest[^>]*>)', r'\1\n' + '\n'.join(f'    <uses-permission android:name="{p}" />' for p in missing), m, count=1)
    m = re.sub(r'android:label="[^"]*"', 'android:label="DZ Star"', m, count=1)
    manifest.write_text(m, encoding='utf-8')
default_test = pathlib.Path('test/widget_test.dart')
if default_test.exists() and 'MyApp(' in default_test.read_text(encoding='utf-8'):
    default_test.unlink()
