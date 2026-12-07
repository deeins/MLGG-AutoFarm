import io
import os
import ssl
import urllib.request
import zipfile

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE

url = 'https://www.nuget.org/api/v2/package/MoonSharp/2.0.0'
out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'libs')
os.makedirs(out_dir, exist_ok=True)

req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
data = urllib.request.urlopen(req, timeout=120, context=ctx).read()
print('downloaded', len(data))

z = zipfile.ZipFile(io.BytesIO(data))
names = [n for n in z.namelist() if n.lower().endswith('.dll')]
print('dlls:', names)
for n in names:
    target = os.path.join(out_dir, os.path.basename(n))
    with open(target, 'wb') as f:
        f.write(z.read(n))
    print('extracted', target, os.path.getsize(target))
