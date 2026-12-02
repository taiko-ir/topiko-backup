#!/bin/sh
# TOPIKO_ROLE=server
# TopikoBackup 1.0.1 | MIT | Topiko
# Single-file POSIX-shell entry point + embedded Python standard-library runtime.
# Signed release updates require explicit administrator approval.
set -eu
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
unset ENV BASH_ENV CDPATH PYTHONPATH PYTHONHOME || true
PYTHON=''
find_python() {
    for p in /usr/bin/python3 /usr/bin/python3.13 /usr/bin/python3.12 /usr/bin/python3.11 /usr/bin/python3.10 /usr/bin/python3.9 /usr/bin/python3.8; do
        if [ -x "$p" ] && "$p" -I -c 'import sys; sys.exit(sys.version_info < (3,8))' 2>/dev/null; then PYTHON=$p; return 0; fi
    done
    return 1
}
if ! find_python; then
    if [ "$(id -u)" != 0 ]; then printf '%s\n' 'TopikoBackup requires Python 3.8+.' >&2; exit 1; fi
    case "${1:-setup}" in
      setup|init|configure|repair)
        if command -v apt-get >/dev/null 2>&1; then apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y python3
        elif command -v dnf >/dev/null 2>&1; then dnf install -y python3; if ! find_python; then dnf install -y python3.9; fi
        else printf '%s\n' 'Install Python 3.8+ manually.' >&2; exit 1; fi;;
      *) printf '%s\n' 'Python 3.8+ required. Run setup.' >&2; exit 1;;
    esac
    find_python || { printf '%s\n' 'Python 3.8+ not found.' >&2; exit 1; }
fi
exec "$PYTHON" -I -c "$(cat <<'__TOPIKO_PY__'
import os, sys, re, json, time, stat, shutil, pathlib, tempfile, subprocess, hashlib, fcntl, contextlib, datetime, socket, argparse, threading, uuid, base64, ipaddress, urllib.request, urllib.parse, getpass, tarfile, signal, shlex, struct
from pathlib import Path
VERSION='1.0.1'
SCRIPT=Path(sys.argv[1]).resolve()
ARGS=sys.argv[2:]
ROLE='server'
BASE=Path('/etc/topiko-backup'+('-server' if ROLE=='server' else ''))
STATE=Path('/var/lib/topiko-backup'+('-server' if ROLE=='server' else ''))
LOG=Path('/var/log/topiko-backup'+('-server' if ROLE=='server' else '')+'.log')
BIN=Path('/usr/local/sbin/topiko-backup'+('-server' if ROLE=='server' else ''))
CRON=Path('/etc/cron.d/topiko-backup'+('-server' if ROLE=='server' else ''))
MIB=1024**2; GIB=1024**3
FORMATS={'zstd':('tar.zst',['--zstd'],1,19,3),'gzip':('tar.gz',['-z'],1,9,6),'bzip2':('tar.bz2',['-j'],1,9,6),'xz':('tar.xz',['-J'],0,9,3),'none':('tar',[],0,0,0)}
EXTS={x[0] for x in FORMATS.values()}; EXTS |= {x+'.age' for x in EXTS}
ID_RE=re.compile(r'^[a-z0-9][a-z0-9_-]{0,39}$'); USER_RE=re.compile(r'^tb-[a-z0-9][a-z0-9_-]{0,27}$')
HEX_RE=re.compile(r'^[a-f0-9]{64}$'); JOB_RE=re.compile(r'^[a-f0-9]{32}$')
PROTOCOL='topiko-upload-v1'; MAX_HEADER=4096
class Error(Exception): pass

def require_root():
    if os.geteuid()!=0: raise Error('Run this command as root (sudo).')
def run(cmd, **kw):
    return subprocess.run([str(x) for x in cmd],check=True,**kw)
def exists(name): return shutil.which(name) is not None
def now(): return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds')
def stamp(): return datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')
def fsync_dir(p):
    fd=os.open(str(p),os.O_RDONLY|os.O_DIRECTORY); os.fsync(fd); os.close(fd)
def private_dir(p):
    p=Path(p); p.mkdir(parents=True,exist_ok=True,mode=0o700)
    s=p.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o077: raise Error('Directory must be root-owned, mode 0700, not a symlink: '+str(p))
    return p

def secure_path(p):
    p=Path(p)
    if not p.is_absolute() or '..' in p.parts or p==Path('/'): raise Error('Use an absolute, dedicated directory.')
    for a in list(reversed(p.parents)):
        if a.exists():
            s=a.lstat()
            if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o022: raise Error('Unsafe parent directory: '+str(a))
    return private_dir(p)
def atomic(p,data,mode=0o600):
    p=Path(p); fd,t=tempfile.mkstemp(prefix='.'+p.name+'.',dir=str(p.parent))
    try:
        os.fchmod(fd,mode)
        with os.fdopen(fd,'wb') as f:
            f.write(data if isinstance(data,bytes) else data.encode()); f.flush(); os.fsync(f.fileno())
        os.replace(t,p); fsync_dir(p.parent)
    finally:
        if os.path.exists(t): os.unlink(t)
def save(p,obj): atomic(p,json.dumps(obj,indent=2,sort_keys=True)+'\n')
def load(p):
    with open(p,encoding='utf-8') as f: return json.load(f)
@contextlib.contextmanager
def lock(p,blocking=True):
    fd=os.open(str(p),os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    try:
        try: fcntl.flock(fd,fcntl.LOCK_EX|(0 if blocking else fcntl.LOCK_NB))
        except BlockingIOError: raise Error('Another operation is running.')
        yield
    finally: os.close(fd)
def log(msg):
    msg=str(msg).replace('\r',' ').replace('\n',' ')[:3000]
    try:
        with lock(STATE/'log.lock'):
            if LOG.exists() and LOG.stat().st_size>=10*MIB:
                for i in range(5,1,-1):
                    src=Path(str(LOG)+'.'+str(i-1)+'.gz'); dst=Path(str(LOG)+'.'+str(i)+'.gz')
                    if src.exists(): os.replace(src,dst)
                import gzip
                dst=Path(str(LOG)+'.1.gz')
                with open(LOG,'rb') as a, gzip.open(str(dst)+'.tmp','wb') as b: shutil.copyfileobj(a,b)
                os.chmod(str(dst)+'.tmp',0o600); os.replace(str(dst)+'.tmp',dst); LOG.unlink()
            fd=os.open(str(LOG),os.O_WRONLY|os.O_APPEND|os.O_CREAT|os.O_NOFOLLOW,0o600)
            with os.fdopen(fd,'a') as f: f.write(now()+' '+msg+'\n')
    except Exception as e: print('Log unavailable: '+str(e),file=sys.stderr)
def sha(p):
    h=hashlib.sha256()
    with open(p,'rb') as f:
        for b in iter(lambda:f.read(MIB),b''): h.update(b)
    return h.hexdigest()
def ident(s):
    if not isinstance(s,str) or not ID_RE.fullmatch(s): raise Error('Use 1–40 lowercase letters, digits, hyphens or underscores.')
    return s
def default_id():
    return re.sub('[^a-z0-9_-]','-',socket.gethostname().lower()).strip('-_')[:28] or 'server'
def username(s):
    if not isinstance(s,str) or not USER_RE.fullmatch(s): raise Error('Username must start with tb- (max 31 characters total).')
    return s
def default_user(s): return 'tb-'+s[:28]
def integer(v,lo,hi):
    if isinstance(v,bool) or not re.fullmatch(r'[0-9]+',str(v)): raise Error('Expected an integer.')
    v=int(v)
    if not lo<=v<=hi: raise Error('Value must be between %s and %s.'%(lo,hi))
    return v
def boolean(v):
    if isinstance(v,bool): return v
    if str(v).lower() in ('y','yes','true','1'): return True
    if str(v).lower() in ('n','no','false','0'): return False
    raise Error('Enter Y or N.')
def choice(v,opts):
    if v not in opts: raise Error('Choose one of: '+', '.join(opts))
    return v
def ask(label,default=None,validate=lambda x:x,secret=False,blank=False):
    while True:
        text=label+(' ['+('Y' if default is True else 'N' if default is False else str(default))+']' if default is not None else '')+': '
        try: v=getpass.getpass(text) if secret else input(text)
        except (EOFError,KeyboardInterrupt): raise Error('Setup cancelled.')
        if v == '' and default is not None: v=default
        if (v is None or v == '') and not blank: print('A value is required.'); continue
        try: return validate(v)
        except (Error,ValueError) as e: print('Invalid: '+str(e))
def yn(label,default=False): return ask(label,default,boolean)
def num(label,default,lo,hi): return ask(label,default,lambda v:integer(v,lo,hi))
def menu_mode(): return ask('Setup mode: 1=Normal, 2=Advanced','1',lambda v:choice(v,['1','2']))=='2'
def header(title):
    color='\033[38;2;17;206;152m' if sys.stdout.isatty() and not os.getenv('NO_COLOR') else ''; end='\033[0m' if color else ''
    print('\n'+color+'TopikoBackup '+VERSION+' | '+title+end+'\n'+'-'*52)
def host(v):
    if not isinstance(v,str) or not re.fullmatch(r'[A-Za-z0-9:][A-Za-z0-9.:-]{0,252}',v): raise Error('Invalid host (use unbracketed IPv6 or DNS name).')
    if ':' in v: ipaddress.IPv6Address(v)
    return v
def public_key(v):
    parts=v.strip().split()
    if len(parts)<2 or parts[0]!='ssh-ed25519': raise Error('Expected an ssh-ed25519 public key.')
    try:
        raw=base64.b64decode(parts[1],validate=True)
        if len(raw)!=51 or raw[:19]!=b'\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20': raise ValueError()
    except Exception: raise Error('Invalid ED25519 public key.')
    return ' '.join(parts[:2])
def fingerprint(key):
    return 'SHA256:'+base64.b64encode(hashlib.sha256(base64.b64decode(public_key(key).split()[1])).digest()).decode().rstrip('=')
def fp_validate(v):
    if not re.fullmatch(r'SHA256:[A-Za-z0-9+/]{43}',v): raise Error('Expected SHA256 fingerprint (43 base64 characters).')
    return v
def notify(cfg,msg):
    if not cfg or not cfg.get('token'): return
    try:
        token=cfg['token']; chat=cfg['chat']
        if not re.fullmatch(r'\d+:[A-Za-z0-9_-]+',token): raise Error('Bad token format')
        data=urllib.parse.urlencode({'chat_id':chat,'text':msg[:3900]}).encode()
        with urllib.request.urlopen('https://api.telegram.org/bot'+token+'/sendMessage',data=data,timeout=12) as r:
            if not json.load(r).get('ok'): raise Error('Telegram rejected message')
    except Exception: log('Telegram notification failed (details suppressed).')
def telegram_prompt(old=None):
    old=old or {}
    if not yn('Telegram notifications',bool(old.get('token'))): return {}
    token=ask('Bot token'+(' (Enter to keep current)' if old.get('token') else ''),secret=True,blank=bool(old.get('token')))
    token=token or old['token']; chat=ask('Chat ID',old.get('chat'))
    return {'token':token,'chat':chat,'success':yn('Notify successful backups',old.get('success',False))}
def validate_telegram(v):
    if not isinstance(v,dict): raise Error('Invalid Telegram configuration.')
    if not v: return {}
    if not re.fullmatch(r'\d+:[A-Za-z0-9_-]+',str(v.get('token',''))) or not str(v.get('chat','')): raise Error('Invalid Telegram token/chat.')
    return {'token':v['token'],'chat':str(v['chat']),'success':boolean(v.get('success',False))}
def json_line(f):
    line=f.readline(MAX_HEADER+1)
    if not line or len(line)>MAX_HEADER or not line.endswith(b'\n'): raise Error('Invalid or missing protocol header.')
    obj=json.loads(line)
    if not isinstance(obj,dict): raise Error('Invalid protocol message.')
    return obj
def send_line(f,obj):
    data=json.dumps(obj,separators=(',',':'),ensure_ascii=True).encode()+b'\n'
    if len(data)>MAX_HEADER: raise Error('Protocol header too long.')
    view=memoryview(data)
    while view:
        n=f.write(view)
        if not n: raise Error('Protocol write failed.')
        view=view[n:]
    f.flush()
def copy_exact(src,dst,n,rate=0):
    h=hashlib.sha256(); start=time.monotonic(); total=0
    while n:
        b=src.read(min(MIB,n))
        if not b: raise Error('Transfer ended before advertised size.')
        dst.write(b); h.update(b); n-=len(b); total+=len(b)
        if rate:
            delay=total/rate-(time.monotonic()-start)
            if delay>0: time.sleep(delay)
    dst.flush(); return h.hexdigest()
def distro():
    vals={}
    for line in Path('/etc/os-release').read_text().splitlines():
        if '=' in line:
            k,v=line.split('=',1); vals[k]=v.strip('"\'')
    return vals.get('ID','unknown'),vals.get('PRETTY_NAME','Linux')
def packages(extra=()):
    require_root(); d,name=distro(); print('Detected:',name)
    deb=['openssh-client' if ROLE=='client' else 'openssh-server','cron','tar','zstd','gzip','bzip2','xz-utils','util-linux','coreutils','ca-certificates']
    rpm=['openssh-clients' if ROLE=='client' else 'openssh-server','cronie','tar','zstd','gzip','bzip2','xz','util-linux','coreutils','ca-certificates','shadow-utils']
    if exists('apt-get'):
        env=dict(os.environ,DEBIAN_FRONTEND='noninteractive'); run(['apt-get','update'],env=env); run(['apt-get','install','-y']+deb+list(extra),env=env)
    elif exists('dnf'): run(['dnf','install','-y']+rpm+list(extra))
    else: raise Error('Unsupported package manager; install dependencies manually.')
def install_base(skip_packages=False):
    require_root(); os.umask(0o077)
    if not skip_packages: packages()
    if not exists('systemctl') or not Path('/run/systemd/system').is_dir(): raise Error('This release requires a running systemd system.')
    for p in (BASE,STATE): secure_path(p)
    if SCRIPT!=BIN:
        atomic(BIN,SCRIPT.read_bytes(),0o755)
    elif not BIN.exists(): raise Error('Installed executable missing.')
    service='cron' if exists('apt-get') else 'crond'
    run(['systemctl','enable','--now',service])
REPO='taiko-ir/topiko-backup'
RELEASE_ASSET='source.sh' if ROLE=='client' else 'destination.sh'
SIGN_NAMESPACE='topiko-backup-release'
SIGN_ID='topiko-release'

def version_tuple(v):
    if not isinstance(v,str) or not re.fullmatch(r'v?\d{1,5}\.\d{1,5}\.\d{1,5}',v): raise Error('Expected numeric release version.')
    return tuple(map(int,v.lstrip('v').split('.')))

def script_version(data):
    if not data.startswith(b'#!/bin/sh\n') or ('# TOPIKO_ROLE='+ROLE+'\n').encode() not in data[:200]: raise Error('Wrong script role.')
    m=re.search(rb"(?m)^VERSION='(\d+\.\d+\.\d+)'$",data)
    if not m: raise Error('Release version not found.')
    return m[1].decode()

def fetch_release(url,limit):
    req=urllib.request.Request(url,headers={'User-Agent':'TopikoBackup/'+VERSION,'Accept':'application/vnd.github+json' if 'api.github.com/' in url else 'application/octet-stream'})
    with urllib.request.urlopen(req,timeout=12) as res:
        u=urllib.parse.urlparse(res.geturl())
        if u.scheme!='https' or u.hostname not in ('api.github.com','github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'): raise Error('Unexpected release download host.')
        data=res.read(limit+1)
    if len(data)>limit: raise Error('Release response too large.')
    return data

def latest_release():
    rows=json.loads(fetch_release('https://api.github.com/repos/'+REPO+'/releases?per_page=30',2*MIB))
    if not isinstance(rows,list): raise Error('Invalid release response.')
    candidates=[]
    for r in rows:
        if r.get('draft') or not r.get('tag_name','').startswith('v'): continue
        try: v=version_tuple(r['tag_name'])
        except Error: continue
        candidates.append((v,r))
    if not candidates: return None
    # Prefer the highest numeric published release, including a clearly marked preview.
    return max(candidates,key=lambda x:x[0])[1]

def check_updates(quiet=False,force=False):
    cache=STATE/'release-check.json'
    with lock(STATE/'release-check.lock',False):
        old=load(cache) if cache.exists() else {}
        if not force and time.time()-old.get('checked',0)<86400: return old
        result={'checked':time.time()}
        try:
            r=latest_release()
            if r: result.update(tag=r['tag_name'],preview=bool(r.get('prerelease')))
        except Exception as e: result['error']=str(e)[:250]
        save(cache,result)
    if not quiet:
        if result.get('error'): print('Update check unavailable:',result['error'])
        elif result.get('tag') and version_tuple(result['tag'])>version_tuple(VERSION): print('New release:',result['tag'], '(pre-release)' if result.get('preview') else '')
        else: print('No newer release found. Current:',VERSION)
    return result

def update_notice():
    p=STATE/'release-check.json'
    try:
        c=load(p)
        if c.get('tag') and version_tuple(c['tag'])>version_tuple(VERSION): print('Update available:',c['tag'],'(pre-release)' if c.get('preview') else '')
    except (OSError,ValueError,Error): pass

def background_check():
    try:
        p=STATE/'release-check.json'
        if p.exists() and time.time()-load(p).get('checked',0)<86400: return
        subprocess.Popen([str(BIN),'check-updates','--quiet'],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
    except Exception: pass

def trust_release_key(path):
    key=public_key(Path(path).read_text()); print('Release signing key fingerprint:',fingerprint(key))
    print('Verify this fingerprint independently with the Topiko maintainer. This is NOT a backup SSH key.')
    if not yn('Trust this release signing key',False): raise Error('Signing key not enrolled.')
    atomic(BASE/'release-signing.pub',key+'\n'); print('Release signing key saved.')

def signed_digest(manifest,sig,asset):
    trust=BASE/'release-signing.pub'
    if not trust.exists(): raise Error('No trusted release signing key. Obtain it independently and run '+str(BIN)+' trust-release-key /path/to/release.pub')
    key=public_key(trust.read_text())
    with tempfile.TemporaryDirectory() as td:
        allowed=Path(td)/'allowed'; signature=Path(td)/'manifest.sig'; allowed.write_text(SIGN_ID+' '+key+'\n'); signature.write_bytes(sig)
        p=subprocess.run(['ssh-keygen','-Y','verify','-f',str(allowed),'-I',SIGN_ID,'-n',SIGN_NAMESPACE,'-s',str(signature)],input=manifest,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=15)
        if p.returncode: raise Error('Release signature invalid or SSH signing unsupported. Update refused.')
    matches=[]
    for line in manifest.decode('ascii').splitlines():
        m=re.fullmatch(r'([a-f0-9]{64}) [ *]([A-Za-z0-9_.-]+)',line)
        if not m: raise Error('Invalid signed checksum manifest.')
        if m[2]==asset: matches.append(m[1])
    if len(matches)!=1: raise Error('Expected exactly one signed checksum for '+asset)
    return matches[0]

def github_update():
    r=latest_release()
    if not r or version_tuple(r['tag_name'])<=version_tuple(VERSION): print('No newer published release.'); return
    tag=r['tag_name']; print('Current:',VERSION,'| Available:',tag,'(pre-release)' if r.get('prerelease') else '')
    if not yn('Download and install this signed release',False): return
    assets={a['name'] for a in r.get('assets',[]) if a.get('state')=='uploaded'}
    needed={RELEASE_ASSET,'SHA256SUMS','SHA256SUMS.sig'}
    if not needed<=assets: raise Error('Release lacks required signed assets: '+', '.join(sorted(needed-assets)))
    url='https://github.com/'+REPO+'/releases/download/'+tag+'/'
    manifest=fetch_release(url+'SHA256SUMS',64*1024); sig=fetch_release(url+'SHA256SUMS.sig',64*1024)
    digest=signed_digest(manifest,sig,RELEASE_ASSET); data=fetch_release(url+RELEASE_ASSET,4*MIB)
    if hashlib.sha256(data).hexdigest()!=digest or version_tuple(script_version(data))!=version_tuple(tag): raise Error('Release digest or version mismatch.')
    with tempfile.TemporaryDirectory() as td:
        p=Path(td)/RELEASE_ASSET; p.write_bytes(data); apply_update(p,digest)

def validate_executable(data):
    script_version(data)
    # Compile embedded Python without executing downloaded code.
    try: py=data.split(b"<<'__TOPIKO_PY__'\n",1)[1].split(b'\n__TOPIKO_PY__\n',1)[0]; compile(py,'release','exec')
    except (IndexError,SyntaxError) as e: raise Error('Invalid embedded Python: '+str(e))
    with tempfile.TemporaryDirectory() as td:
        p=Path(td)/'release.sh'; p.write_bytes(data); run(['sh','-n',p])

def update_local(path,digest):
    if not HEX_RE.fullmatch(digest): raise Error('Supply the release SHA256 from an independently trusted source.')
    data=Path(path).read_bytes()
    if hashlib.sha256(data).hexdigest()!=digest: raise Error('SHA256 mismatch.')
    validate_executable(data)
    installed=BIN.read_bytes()
    if version_tuple(script_version(data))<=version_tuple(script_version(installed)): raise Error('Use rollback for an older version; update requires a newer release.')
    atomic(Path(str(BIN)+'.previous'),installed,0o700); atomic(BIN,data,0o755)
    print('Updated executable. Configuration retained. Previous executable:',str(BIN)+'.previous')

def rollback_local():
    previous=Path(str(BIN)+'.previous')
    if not previous.exists(): raise Error('No previous executable available.')
    data=previous.read_bytes(); validate_executable(data)
    print('Rollback to',script_version(data))
    if not yn('Restore previous executable',False): return False
    atomic(BIN,data,0o755); print('Previous executable restored; configuration retained.'); return True

def update_menu():
    print('1 Check GitHub and install signed update\n2 Install local file with trusted SHA256\n3 Enroll trusted release signing key\n4 Roll back previous version\n0 Back')
    opt=ask('Select option','0')
    if opt=='1': github_update(); return True
    elif opt=='2': apply_update(ask('Release script file'),ask('Trusted SHA256')); return True
    elif opt=='3': trust_release_key(ask('Release signing public key file'))
    elif opt=='4': rollback(); return True
    return False

def show_logs():
    if LOG.exists(): run(['tail','-n','80',LOG])
    else: print('No logs yet.')

def cron_expr(v):
    # Numeric five-field Vixie cron, no shell metacharacters, no macros.
    fields=v.split(); limits=[(0,59),(0,23),(1,31),(1,12),(0,7)]
    if len(fields)!=5: raise Error('Expected five numeric cron fields.')
    for field,(lo,hi) in zip(fields,limits):
        for part in field.split(','):
            m=re.fullmatch(r'(\*|\d+|\d+-\d+)(?:/(\d+))?',part)
            if not m: raise Error('Unsupported cron expression.')
            base,step=m.groups()
            if step and not 1<=int(step)<=hi-lo+1: raise Error('Invalid cron step.')
            if base!='*':
                nums=list(map(int,base.split('-')))
                if any(not lo<=i<=hi for i in nums) or nums!=sorted(nums): raise Error('Invalid cron range.')
                if step and len(nums)==1: raise Error('Use a range or * with cron step.')
    return ' '.join(fields)

import pwd, grp, concurrent.futures
CONF=BASE/'config.json'; SOURCES=BASE/'sources'; HOMES=Path('/var/lib/topiko-backup-accounts'); GROUP='topiko-upload'; UNIT='topiko-backup-receiver.service'; UNITFILE=Path('/etc/systemd/system')/UNIT; SOCKDIR=Path('/run/topiko-backup-server'); SOCK=SOCKDIR/'receiver.sock'
BACKUP_RE=re.compile(r'^(\d{8}T\d{6}Z)_([a-f0-9]{32})_([a-f0-9]{64})\.(tar(?:\.(?:zst|gz|bz2|xz))?(?:\.age)?)$')
DEFAULT={'allowed_ip':'Any','policy':'both','max_count':100,'max_age_days':30,'protect_hours':24,'quota_bytes':0,'max_bytes':0,'min_free':10,'expected_minutes':60,'min_interval_seconds':300,'upload_timeout':7200,'incomplete_hours':24,'missing_alert':False,'telegram':{}}
GUARD=threading.Lock(); RESERVATIONS={}; WORKERS=8

def root_cfg(): return load(CONF)
def source_names(): return sorted(p.stem for p in SOURCES.glob('*.json') if ID_RE.fullmatch(p.stem))
def sfile(n): return SOURCES/(ident(n)+'.json')
def source(n): return load(sfile(n))
def storage(c): return Path(root_cfg()['storage'])/c['name']
def source_lock(c,blocking=False): return lock(STATE/('source-'+c['name']+'.lock'),blocking)
def policy_validate(c):
    if not isinstance(c,dict): raise Error('Expected source JSON object.')
    if set(c)-set(DEFAULT)-{'name','user','public_key','uid','registered','disabled'}: raise Error('Unknown source configuration fields.')
    c=dict(DEFAULT,**c); c['name']=ident(c.get('name','')); c['user']=username(c.get('user',default_user(c['name']))); c['public_key']=public_key(c.get('public_key',''))
    if c['allowed_ip']!='Any': c['allowed_ip']=str(ipaddress.ip_network(c['allowed_ip'],strict=False))
    c['policy']=choice(c['policy'],['count','days','both','none'])
    for k,a,b in [('max_count',1,1000000),('max_age_days',1,36500),('protect_hours',1,87600),('quota_bytes',0,2**60),('max_bytes',0,2**60),('min_free',1,90),('expected_minutes',1,525600),('min_interval_seconds',1,86400),('upload_timeout',60,86400),('incomplete_hours',1,720)]: c[k]=integer(c[k],a,b)
    c['missing_alert']=boolean(c['missing_alert']); c['telegram']=validate_telegram(c['telegram']); c['disabled']=boolean(c.get('disabled',False))
    return c

def size_prompt(label,old):
    default='Auto' if not old else str(old)+'B'
    def parse(v):
        if v.lower()=='auto': return 0
        m=re.fullmatch(r'(\d+)(B|MiB|GiB|TiB)?',v,re.I)
        if not m: raise Error('Enter Auto or a size e.g. 50GiB.')
        return integer(int(m[1])*{None:GIB,'b':1,'mib':MIB,'gib':GIB,'tib':1024*GIB}[m[2].lower() if m[2] else None],1,2**60)
    return ask(label,default,parse)
def auto_sizes(c):
    u=shutil.disk_usage(root_cfg()['storage']); available=max(0,u.free-u.total*c['min_free']//100)
    quota=c['quota_bytes'] or min(u.total//5,available)
    maximum=c['max_bytes'] or max(0,quota//2)
    if not quota or not maximum or maximum>quota: raise Error('Insufficient capacity or max backup size exceeds quota.')
    c.update(quota_bytes=quota,max_bytes=maximum); return c

def ssh_service():
    name='ssh' if exists('apt-get') else 'sshd'; run(['systemctl','enable','--now',name]); run(['/usr/sbin/sshd','-t'])
SSH_CONFIG=Path('/etc/ssh/sshd_config')
SSH_START='# BEGIN TOPIKO BACKUP UPLOAD ACCOUNTS'
SSH_END='# END TOPIKO BACKUP UPLOAD ACCOUNTS'
SSH_RULES={'authenticationmethods':'publickey','pubkeyauthentication':'yes','passwordauthentication':'no','kbdinteractiveauthentication':'no','authorizedkeysfile':'.ssh/authorized_keys','authorizedkeyscommand':'none','trustedusercakeys':'none','disableforwarding':'yes','permittty':'no','permituserrc':'no','forcecommand':PROTOCOL,'maxsessions':'1','permittunnel':'no'}
def harden_ssh():
    # Only the dedicated group is affected. Validate a candidate before installing it; roll back on reload failure.
    p=SSH_CONFIG; st=p.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_uid!=0 or st.st_mode&0o022: raise Error('Unsafe or nonstandard sshd_config; configure SSH manually.')
    group=grp.getgrnam(GROUP); managed={source(n)['user'] for n in source_names()}
    actual=set(group.gr_mem)|{u.pw_name for u in pwd.getpwall() if u.pw_gid==group.gr_gid}
    if actual-managed: raise Error('Upload group contains unmanaged accounts; refusing to alter SSH settings.')
    rules=SSH_START+'\nMatch Group '+GROUP+'\n'+''.join('    '+k+' '+v+'\n' for k,v in SSH_RULES.items())+'Match all\n'+SSH_END+'\n'
    original=p.read_bytes(); text=original.decode()
    if SSH_START in text or SSH_END in text:
        if text.count(SSH_START)!=1 or text.count(SSH_END)!=1 or rules not in text: raise Error('Existing Topiko SSH block changed; review it manually.')
        run(['/usr/sbin/sshd','-t']); return
    candidate=original.rstrip(b'\n')+b'\n\n'+rules.encode()
    fd,tmp=tempfile.mkstemp(prefix='.topiko-sshd-',dir=str(p.parent))
    service='ssh' if exists('apt-get') else 'sshd'
    try:
        with os.fdopen(fd,'wb') as f: f.write(candidate); f.flush(); os.fsync(f.fileno())
        run(['/usr/sbin/sshd','-t','-f',tmp])
        backup=BASE/'sshd_config.before-topiko'
        if not backup.exists(): atomic(backup,original)
        atomic(p,candidate,stat.S_IMODE(st.st_mode))
        try:
            if exists('restorecon'): run(['restorecon',p])
            run(['/usr/sbin/sshd','-t']); run(['systemctl','reload',service])
        except Exception:
            atomic(p,original,stat.S_IMODE(st.st_mode))
            if exists('restorecon'): subprocess.run(['restorecon',str(p)])
            subprocess.run(['systemctl','reload',service]); raise Error('SSH configuration rollback performed after reload failure.')
    finally: os.unlink(tmp)
    print('Dedicated SSH upload group hardened. Existing SSH users are not targeted.')
def check_effective_ssh(c):
    addr='127.0.0.1' if c['allowed_ip']=='Any' else str(ipaddress.ip_network(c['allowed_ip'],strict=False).network_address)
    out=run(['/usr/sbin/sshd','-T','-C','user='+c['user']+',host=topiko-client,addr='+addr],stdout=subprocess.PIPE,text=True).stdout
    effective=dict(line.split(' ',1) for line in out.splitlines() if ' ' in line)
    bad=[k for k,v in SSH_RULES.items() if effective.get(k)!=v]
    if bad: raise Error('Existing SSH Match rules conflict: '+', '.join(bad)+'. Resolve before enabling this source.')
def host_fingerprint():
    # The standard ED25519 host key; custom HostKey paths can be checked manually.
    p=Path('/etc/ssh/ssh_host_ed25519_key.pub')
    if not p.exists(): raise Error('Default ED25519 host key not found; inspect sshd HostKey configuration.')
    print(fingerprint(p.read_text()))
def cron_write():
    c=root_cfg(); h,m=map(int,c['cleanup'].split(':'))
    text='# Managed by TopikoBackup\nSHELL=/bin/sh\nPATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n%d %d * * * root %s maintenance >/dev/null 2>&1\n*/5 * * * * root %s monitor >/dev/null 2>&1\n'%(m,h,BIN,BIN)
    atomic(CRON,text,0o644)
def cleanup_time(v):
    if not re.fullmatch(r'(?:[01]\d|2[0-3]):[0-5]\d',v): raise Error('Enter HH:MM.')
    return v

def initialize(path,cleanup):
    root=secure_path(path)
    if any(root==x or x in root.parents or root in x.parents for x in (BASE,STATE,HOMES)): raise Error('Storage must be separate from program/configuration directories.')
    marker=root/'.topiko-vault';
    if marker.exists():
        if marker.is_symlink() or marker.read_text()!='TopikoBackup vault v1\n': raise Error('Invalid storage marker.')
    else:
        if any(root.iterdir()): raise Error('Choose a new or empty dedicated storage directory.')
        atomic(marker,'TopikoBackup vault v1\n')
    if CONF.exists() and root!=Path(root_cfg()['storage']): raise Error('Changing the storage root after install requires an offline migration (see README).')
    if not exists('groupadd'): raise Error('groupadd unavailable.')
    try: grp.getgrnam(GROUP)
    except KeyError: run(['groupadd','--system',GROUP])
    private_dir(SOURCES); HOMES.mkdir(mode=0o755,exist_ok=True)
    st=HOMES.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid!=0 or st.st_mode&0o022: raise Error('Unsafe SSH account root.')
    os.chmod(HOMES,0o755)
    save(CONF,{'storage':str(root),'cleanup':cleanup_time(cleanup)})
    harden_ssh()
    unit='''[Unit]
Description=TopikoBackup isolated write-only receiver
After=local-fs.target
[Service]
Type=simple
ExecStart=/usr/local/sbin/topiko-backup-server daemon
Restart=on-failure
RestartSec=3
User=root
Group=root
UMask=0077
RuntimeDirectory=topiko-backup-server
RuntimeDirectoryMode=0750
NoNewPrivileges=yes
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
LockPersonality=yes
[Install]
WantedBy=multi-user.target
'''
    atomic(UNITFILE,unit,0o644); run(['systemctl','daemon-reload']); run(['systemctl','enable','--now',UNIT]); cron_write()

def account_home(c): return HOMES/c['user']
def write_authorized(c):
    h=account_home(c); h.mkdir(mode=0o755,exist_ok=True)
    for p in (HOMES,h):
        s=p.lstat()
        if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o022: raise Error('Unsafe SSH home: '+str(p))
    os.chmod(h,0o755)
    ssh=h/'.ssh'; ssh.mkdir(mode=0o755,exist_ok=True)
    s=ssh.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o022: raise Error('Unsafe SSH key directory.')
    os.chmod(ssh,0o755)
    opts='restrict,command="'+PROTOCOL+'"'
    if c['allowed_ip']!='Any': opts+=',from="'+c['allowed_ip']+'"'
    atomic(ssh/'authorized_keys', '' if c.get('disabled') else opts+' '+c['public_key']+'\n',0o644)
    # Default SELinux file labels for standard home trees are addressed through semanage/restorecon by administrator if needed.
    if exists('restorecon'): subprocess.run(['restorecon','-RF',str(h)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
def register(c):
    c=policy_validate(c); n=c['name']; previous=source(n) if sfile(n).exists() else None
    if previous and previous['user']!=c['user']: raise Error('Changing an existing account username is not supported; create another source.')
    for other in source_names():
        q=source(other)
        if other!=n and (q['user']==c['user'] or q['public_key']==c['public_key']): raise Error('Account name or public key already assigned to another source.')
    c=auto_sizes(c); h=account_home(c)
    with source_lock(c,False):
        try: p=pwd.getpwnam(c['user'])
        except KeyError:
            if previous: raise Error('Managed account missing; use repair after investigating.')
            run(['useradd','--system','--no-create-home','--home-dir',h,'--shell',BIN,'--gid',GROUP,c['user']]); p=pwd.getpwnam(c['user'])
        else:
            if not previous or p.pw_uid!=previous['uid']: raise Error('Refusing to adopt an existing unmanaged account.')
        if p.pw_shell!=str(BIN) or p.pw_dir!=str(h) or p.pw_gid!=grp.getgrnam(GROUP).gr_gid: raise Error('Managed account properties changed; investigate.')
        run(['usermod','-L',c['user']]); c['uid']=p.pw_uid; c['registered']=previous['registered'] if previous else time.time()
        private_dir(storage(c)); save(sfile(n),c)
        try: check_effective_ssh(c)
        except Exception:
            c['disabled']=True; save(sfile(n),c); write_authorized(c); raise
        write_authorized(c)
    print('Registered:',n,'| SSH user:',c['user'],'| quota:',c['quota_bytes']//MIB,'MiB | max file:',c['max_bytes']//MIB,'MiB')
    print('DESTINATION host fingerprint: copy ONLY the SHA256:... line into SOURCE setup:'); host_fingerprint()
    print('Next on SOURCE: sudo topiko-backup test --profile '+n)
    log('Configured source '+n)

def source_prompt(advanced,old=None):
    old=old or {}; print('SOURCE terminal: sudo topiko-backup key --profile PROFILE (or sudo bash source.sh key --profile PROFILE).')
    print('Copy the ENTIRE ssh-ed25519 public key line, not SHA256:... and never a private key.')
    n=ask('Source name (same as source profile)',old.get('name'),ident); c=dict(DEFAULT,**old); c['name']=n
    c['user']=ask('SSH backup username',old.get('user',default_user(n)),username)
    c['public_key']=ask('Source ED25519 public key',old.get('public_key'),public_key)
    print('Retention never deletes the newest archive or archives within the protected window (default 24h).')
    if advanced:
        c['allowed_ip']=ask('Allowed source IP/CIDR (Any = no IP filter)',c['allowed_ip'],lambda v:'Any' if v=='Any' else str(ipaddress.ip_network(v,strict=False)))
        c['policy']=ask('Retention (count/days/both/none)',c['policy'],lambda v:choice(v,['count','days','both','none']))
        if c['policy'] in ('count','both'): c['max_count']=num('Maximum backup count',c['max_count'],1,1000000)
        if c['policy'] in ('days','both'): c['max_age_days']=num('Maximum age (days)',c['max_age_days'],1,36500)
        c['protect_hours']=num('Minimum protected age (hours; last backup always protected)',c['protect_hours'],1,87600)
        c['quota_bytes']=size_prompt('Storage quota (Auto or e.g. 50GiB)',c['quota_bytes']); c['max_bytes']=size_prompt('Maximum backup size (Auto or e.g. 10GiB)',c['max_bytes'])
        c['min_free']=num('Minimum free disk percent',c['min_free'],1,90); c['expected_minutes']=num('Expected interval (minutes)',c['expected_minutes'],1,525600)
        c['min_interval_seconds']=num('Minimum seconds between accepted new backups',c['min_interval_seconds'],1,86400)
        c['upload_timeout']=num('Maximum upload duration (seconds)',c['upload_timeout'],60,86400); c['incomplete_hours']=num('Incomplete file retention hours',c['incomplete_hours'],1,720)
        c['missing_alert']=yn('Alert when backup is missing',c['missing_alert']); c['telegram']=telegram_prompt(c['telegram'])
    else:
        c['policy']='both'; c['max_count']=num('Maximum backup count',c['max_count'],1,1000000); c['max_age_days']=num('Maximum age (days)',c['max_age_days'],1,36500); c['expected_minutes']=num('Expected source interval (minutes)',c['expected_minutes'],1,525600); c['min_interval_seconds']=max(1,min(300,c['expected_minutes']*30))
    return c

def setup(a):
    install_base(a.skip_packages); ssh_service(); header('DESTINATION SETUP | machine storing backups'); advanced=menu_mode()
    old=root_cfg() if CONF.exists() else {}
    path=ask('Storage directory',old.get('storage','/backups'),lambda v:str(Path(v)))
    cleanup=ask('Daily cleanup time',old.get('cleanup','03:00'),cleanup_time) if advanced else old.get('cleanup','03:00')
    initialize(path,cleanup); print('DESTINATION host fingerprint (copy SHA256:... to SOURCE setup):'); host_fingerprint()
    print('SOURCE setup next: sudo bash source.sh setup (on the other machine).')
    print('If the source public key is not available, choose N now; register later with sudo topiko-backup-server register.')
    if yn('Register a source now (only if you have its public key)',False): register(source_prompt(advanced))

SHORT_RE=re.compile(r'^(\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2}Z)_([a-f0-9]{12})\.(tar(?:\.(?:zst|gz|bz2|xz))?(?:\.age)?)$')
def meta_path(p): return p.parent/('.meta-'+p.name+'.json')
def archive_meta(p):
    m=BACKUP_RE.fullmatch(p.name)
    if m: return m
    q=SHORT_RE.fullmatch(p.name)
    if not q: return None
    # Fail closed on missing/corrupt metadata rather than omit archives from quotas or retention.
    try:
        info=load(meta_path(p)); header_validate(info)
        if info.get('op')!='upload' or info['job'][:12]!=q[2] or info['format']!=q[3] or info['size']!=p.stat().st_size: raise ValueError()
        ts=datetime.datetime.strptime(q[1],'%Y-%m-%d_%H-%M-%SZ').strftime('%Y%m%dT%H%M%SZ')
        return (None,ts,info['job'],info['sha256'],info['format'])
    except Exception: raise Error('Missing/invalid archive metadata: '+p.name)

def entries(c):
    out=[]
    for p in storage(c).iterdir():
        m=archive_meta(p) if p.is_file() and not p.is_symlink() else None
        if m:
            ts=datetime.datetime.strptime(m[1],'%Y%m%dT%H%M%SZ').replace(tzinfo=datetime.timezone.utc).timestamp()
            out.append((ts,p,m))
    return sorted(out,key=lambda a:(a[0],a[1].name),reverse=True)
def receipt(meta): return {'status':'ok','job':meta['job'],'sha256':meta['sha256'],'size':meta['size']}
def header_validate(h):
    if type(h.get('version')) is not int or h.get('version')!=1 or h.get('op') not in ('ping','upload'): raise Error('Unsupported request.')
    if h['op']=='ping': return h
    if set(h)!= {'op','version','job','sha256','size','format'} or not isinstance(h['job'],str) or not JOB_RE.fullmatch(h['job']) or not isinstance(h['sha256'],str) or not HEX_RE.fullmatch(h['sha256']) or not isinstance(h['format'],str) or h['format'] not in EXTS or type(h['size']) is not int or h['size']<=0: raise Error('Invalid upload metadata.')
    return h

def retention(c):
    # Run only under per-source lock; keep the latest and a minimum protected window regardless of count/age.
    es=entries(c); t=time.time(); removed=0
    for i,(ts,p,m) in enumerate(es):
        if i==0 or t-ts<c['protect_hours']*3600: continue
        count=c['policy'] in ('count','both') and i>=c['max_count']; age=c['policy'] in ('days','both') and t-ts>c['max_age_days']*86400
        if count or age:
            p.unlink(); meta_path(p).unlink(missing_ok=True); removed+=1; log(c['name']+' retention removed '+p.name)
    for p in storage(c).glob('.part-*'):
        if p.is_file() and not p.is_symlink() and re.fullmatch(r'\.part-[a-f0-9]{32}',p.name) and t-p.stat().st_mtime>c['incomplete_hours']*3600: p.unlink()
    for p in storage(c).glob('.meta-*.json'):
        name=p.name[6:-5]
        if SHORT_RE.fullmatch(name) and not (p.parent/name).exists() and t-p.stat().st_mtime>c['incomplete_hours']*3600: p.unlink()
    if removed: fsync_dir(storage(c))
    return removed

def check_access(c,uid):
    if c.get('disabled') or uid!=c['uid']: raise Error('Source disabled or account mismatch.')
    p=pwd.getpwuid(uid)
    if p.pw_name!=c['user'] or p.pw_shell!=str(BIN) or p.pw_gid!=grp.getgrnam(GROUP).gr_gid: raise Error('Source account identity changed.')
def by_uid(uid):
    if uid==0: raise Error('Root is not an upload identity.')
    for n in source_names():
        c=source(n)
        if c['uid']==uid: check_access(c,uid); return c
    raise Error('Unknown upload account.')
def handle(conn):
    c=None; reservation=None; tmp=None; f=None; start=time.monotonic(); timer=None
    def abort():
        try: conn.shutdown(socket.SHUT_RDWR)
        except OSError: pass
    try:
        pid,uid,gid=struct.unpack('3i',conn.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,struct.calcsize('3i'))); c=by_uid(uid)
        conn.settimeout(30); timer=threading.Timer(30,abort); timer.daemon=True; timer.start(); f=conn.makefile('rwb',buffering=0); h=header_validate(json_line(f)); timer.cancel(); timer=None
        if h['op']=='ping': send_line(f,{'status':'ok','source':c['name'],'version':1}); return
        with source_lock(c):
            c=source(c['name']); check_access(c,uid); es=entries(c)
            # Idempotent receipt if the client lost the ACK after commit.
            for ts,p,m in es:
                if m[2]==h['job']:
                    if m[3]!=h['sha256'] or m[4]!=h['format'] or p.stat().st_size!=h['size'] or sha(p)!=h['sha256']: raise Error('Job ID collision or stored data integrity failure.')
                    send_line(f,receipt(h)); return
            if es and time.time()-es[0][1].stat().st_mtime<c['min_interval_seconds']: raise Error('Upload rate limit; retry later.')
            if h['size']>c['max_bytes']: raise Error('Maximum backup size exceeded.')
            used=sum(p.stat().st_size for _,p,_ in es)+sum(p.stat().st_size for p in storage(c).glob('.part-*') if p.is_file())
            if used+h['size']>c['quota_bytes']: raise Error('Source quota exceeded; no existing backup deleted to make room.')
            with GUARD:
                u=shutil.disk_usage(storage(c)); free=u.free-u.total*c['min_free']//100-sum(RESERVATIONS.values())
                if h['size']>free: raise Error('Destination disk reserve reached.')
                reservation=c['name']; RESERVATIONS[reservation]=h['size']
            timer=threading.Timer(c['upload_timeout'],abort); timer.daemon=True; timer.start()
            tmp=storage(c)/('.part-'+uuid.uuid4().hex); digest=hashlib.sha256(); remaining=h['size']; conn.settimeout(30)
            with open(tmp,'xb') as out:
                send_line(f,{'status':'ready'})
                while remaining:
                    if time.monotonic()-start>c['upload_timeout']: raise Error('Upload duration exceeded.')
                    b=f.read(min(MIB,remaining))
                    if not b: raise Error('Incomplete upload.')
                    if shutil.disk_usage(storage(c)).free-shutil.disk_usage(storage(c)).total*c['min_free']//100<len(b): raise Error('Destination disk reserve reached during transfer.')
                    out.write(b); digest.update(b); remaining-=len(b)
                if digest.hexdigest()!=h['sha256']: raise Error('SHA256 mismatch.')
                out.flush(); os.fsync(out.fileno())
            # Destination-generated UTC time + validated opaque ID. Hard link guarantees no overwrite.
            short_time=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d_%H-%M-%SZ')
            final=storage(c)/(short_time+'_'+h['job'][:12]+'.'+h['format'])
            if final.exists(): raise Error('Archive filename collision; retry later.')
            # Metadata is durable before the archive becomes visible. No upload account can edit it.
            save(meta_path(final),h)
            os.link(tmp,final,follow_symlinks=False); tmp.unlink(); tmp=None; fsync_dir(storage(c))
            timer.cancel(); timer=None
            log(c['name']+' committed '+final.name+' bytes='+str(h['size']))
            send_line(f,receipt(h))
            try: retention(c)
            except Exception as e: log(c['name']+' retention error: '+str(e))
            if c['telegram'].get('success'): notify(c['telegram'],'TopikoBackup received | '+c['name']+' | '+str(h['size'])+' bytes | SHA256 verified')
    except Exception as e:
        log((c['name'] if c else 'unknown')+' rejected: '+str(e))
        if f:
            try: send_line(f,{'status':'error','error':str(e)[:250] if isinstance(e,Error) else 'Receiver error; see destination logs.'})
            except Exception: pass
    finally:
        if timer: timer.cancel()
        if tmp:
            try: tmp.unlink(missing_ok=True)
            except OSError: pass
        if reservation:
            with GUARD: RESERVATIONS.pop(reservation,None)
        if f: f.close()
        conn.close()

def daemon():
    require_root(); os.umask(0o077); root=Path(root_cfg()['storage']); secure_path(root); g=grp.getgrnam(GROUP).gr_gid
    SOCKDIR.mkdir(mode=0o750,exist_ok=True); os.chown(SOCKDIR,0,g); os.chmod(SOCKDIR,0o750)
    if SOCK.exists(): SOCK.unlink()
    with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as server:
        server.bind(str(SOCK)); os.chown(SOCK,0,g); os.chmod(SOCK,0o660); server.listen(WORKERS)
        slots=threading.BoundedSemaphore(WORKERS)
        def worker(conn):
            try: handle(conn)
            finally: slots.release()
        with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as pool:
            log('Receiver started')
            while True:
                conn,_=server.accept()
                if not slots.acquire(False): conn.close(); continue
                pool.submit(worker,conn)

def bridge():
    # SSH login shell: no evaluation, no command dispatch, no filesystem access to the vault.
    if os.geteuid()==0 or ARGS!=['-c',PROTOCOL] or os.environ.get('SSH_ORIGINAL_COMMAND')!=PROTOCOL: raise Error('This account only accepts TopikoBackup uploads.')
    src=sys.stdin.buffer; dst=sys.stdout.buffer
    h=header_validate(json_line(src))
    with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as s:
        s.settimeout(120); s.connect(str(SOCK)); f=s.makefile('rwb',buffering=0)
        send_line(f,h); reply=json_line(f); send_line(dst,reply)
        if h['op']=='upload' and reply.get('status')=='ready':
            # SocketIO.write may be partial; use sendall. No user-controlled command ever runs.
            remaining=h['size']
            while remaining:
                b=src.read(min(MIB,remaining))
                if not b: raise Error('Incomplete upload.')
                s.sendall(b); remaining-=len(b)
            reply=json_line(f); send_line(dst,reply)
        f.close()
        if reply.get('status')!='ok': return 1
    return 0

def maintenance():
    for n in source_names():
        try:
            c=source(n)
            with source_lock(c): retention(c)
        except Exception as e: log(n+' cleanup skipped: '+str(e))
def monitor():
    with lock(STATE/'monitor.lock',False):
        for n in source_names():
            try:
                c=source(n)
                if c.get('disabled') or not c['missing_alert']: continue
                es=entries(c); last=es[0][0] if es else c['registered']; p=STATE/('alert-'+n+'.json'); st=load(p) if p.exists() else {}; missing=time.time()-last>max(120,c['expected_minutes']*60*2)
                if missing and (not st.get('missing') or time.time()-st.get('sent',0)>86400):
                    msg='TopikoBackup ALERT | '+n+' | No backup received within expected window'; log(msg); notify(c['telegram'],msg); save(p,{'missing':True,'sent':time.time()})
                elif not missing and st.get('missing'): save(p,{'missing':False}); log(n+' missing backup recovered')
            except Exception as e: log(n+' monitor error: '+str(e))
def status():
    print('Storage:',root_cfg()['storage']); print('Receiver:',subprocess.run(['systemctl','is-active',UNIT],capture_output=True,text=True).stdout.strip())
    for n in source_names():
        c=source(n); es=entries(c); used=sum(p.stat().st_size for _,p,_ in es); print(n,'|',c['user'],'|','disabled' if c.get('disabled') else 'active','|',len(es),'backups |',used//MIB,'MiB | last:',datetime.datetime.fromtimestamp(es[0][0],datetime.timezone.utc).isoformat(timespec='seconds') if es else '-')
def show_list(n):
    c=source(n)
    for ts,p,m in entries(c): print(p.name,'|',p.stat().st_size,'bytes')
def choose_source():
    ns=source_names()
    if not ns: raise Error('No registered sources.')
    print('Sources:',', '.join(ns)); return ask('Source name',ns[0],lambda v:choice(v,ns))
def export(n,name,dst):
    if not (BACKUP_RE.fullmatch(name) or SHORT_RE.fullmatch(name)): raise Error('Use an exact backup filename from list.')
    c=source(n); p=storage(c)/name; dst=Path(dst)
    if not dst.is_absolute() or dst.exists() or dst.is_symlink(): raise Error('Export to a new absolute file path.')
    for a in list(reversed(dst.parents)):
        st=a.lstat()
        if not stat.S_ISDIR(st.st_mode) or st.st_uid!=0 or st.st_mode&0o022: raise Error('Export parent must be root-owned and not writable by others: '+str(a))
    with source_lock(c):
        if p.is_symlink() or not p.is_file(): raise Error('Backup not found.')
        m=archive_meta(p)
        if sha(p)!=m[3]: raise Error('Stored SHA256 mismatch.')
        try:
            with open(p,'rb') as a, open(dst,'xb') as b: shutil.copyfileobj(a,b,MIB); b.flush(); os.fsync(b.fileno())
            if sha(dst)!=m[3]: raise Error('Export checksum failed.')
        except Exception:
            # Destination is a new path; preserve partial file for admin inspection, never delete arbitrary paths.
            raise
    print('Exported and verified:',dst)
def set_disabled(n,value):
    c=source(n)
    with source_lock(c):
        if not value: check_effective_ssh(c)
        c['disabled']=value; save(sfile(n),c); write_authorized(c)
    print(n,'disabled' if value else 'enabled')
def verify(n):
    c=source(n)
    with source_lock(c):
        bad=[]
        for _,p,m in entries(c):
            if sha(p)!=m[3]: bad.append(p.name)
        if bad: raise Error('Checksum failures: '+', '.join(bad))
    print('All stored checksums verified for',n)
def repair():
    install_base(False); ssh_service(); c=root_cfg(); initialize(c['storage'],c['cleanup'])
    for n in source_names():
        s=source(n); check_access(dict(s,disabled=False),s['uid']); secure_path(storage(s)); check_effective_ssh(s); write_authorized(s)
    run(['systemctl','restart',UNIT]); print('Receiver repaired. Test from each source.')
def uninstall():
    if not yn('Disable receiver and cron, retain all backups/configuration?',False): return
    for n in source_names(): set_disabled(n,True)
    run(['systemctl','disable','--now',UNIT]); CRON.unlink(missing_ok=True); UNITFILE.unlink(missing_ok=True); run(['systemctl','daemon-reload'])
    # Keep executable as restricted login shell until admin removes dedicated users; do not make their shell unrestricted.
    print('Receiver disabled. Data, accounts, restricted shell and configuration retained.')
def apply_update(path,digest):
    with lock(STATE/'update.lock',False):
        update_local(path,digest)
        try: run(['systemctl','restart',UNIT]); run(['systemctl','is-active','--quiet',UNIT])
        except Exception:
            atomic(BIN,Path(str(BIN)+'.previous').read_bytes(),0o755); run(['systemctl','restart',UNIT]); raise Error('Receiver restart failed; previous executable restored.')

def rollback():
    with lock(STATE/'update.lock',False):
        prev=Path(str(BIN)+'.previous')
        if not prev.exists(): raise Error('No previous executable available.')
        current=BIN.read_bytes(); data=prev.read_bytes(); validate_executable(data); v=script_version(data)
        print('Rollback to',v,'; receiver will restart. New names will be converted to legacy names if required.')
        if not yn('Restore previous executable',False): return
        run(['systemctl','stop',UNIT])
        try:
            if version_tuple(v)<(1,0,1):
                for n in source_names():
                    c=source(n)
                    with source_lock(c,True):
                        for _,p,m in entries(c):
                            if not SHORT_RE.fullmatch(p.name): continue
                            if sha(p)!=m[3]: raise Error('Cannot roll back corrupt archive: '+p.name)
                            dest=p.parent/(m[1]+'_'+m[2]+'_'+m[3]+'.'+m[4])
                            if dest.exists(): raise Error('Legacy filename already exists: '+dest.name)
                            os.rename(p,dest); fsync_dir(p.parent); meta_path(p).unlink(missing_ok=True); fsync_dir(p.parent)
            atomic(BIN,data,0o755)
            try: run(['systemctl','start',UNIT]); run(['systemctl','is-active','--quiet',UNIT])
            except Exception:
                atomic(BIN,current,0o755); raise
        finally: run(['systemctl','start',UNIT])
        print('Previous executable restored; configuration retained.')
def menu():
    while True:
        header('DESTINATION MANAGER | receives backups'); status(); update_notice(); print('1 Register source\n2 Edit source / retention\n3 List backups\n4 Export backup (admin only)\n5 Verify stored checksums\n6 Run cleanup now\n7 Enable/disable source\n8 Status & logs\n9 SSH host fingerprint\n10 Diagnose & repair\n11 Updates / rollback\n12 Uninstall/disable\n0 Exit')
        opt=ask('Select option','0')
        try:
            if opt=='0': return
            if opt=='1': register(source_prompt(menu_mode()))
            elif opt=='2': register(source_prompt(True,source(choose_source())))
            elif opt=='3': show_list(choose_source())
            elif opt=='4':
                n=choose_source(); show_list(n); export(n,ask('Exact backup filename'),ask('New absolute export path'))
            elif opt=='5': verify(choose_source())
            elif opt=='6': maintenance(); print('Cleanup complete (see logs for skipped sources).')
            elif opt=='7':
                n=choose_source(); set_disabled(n,not source(n).get('disabled',False))
            elif opt=='8': status(); show_logs()
            elif opt=='9': host_fingerprint()
            elif opt=='10': repair()
            elif opt=='11':
                if update_menu(): return
            elif opt=='12': uninstall(); return
            else: print('Invalid option.')
        except Exception as e: print('ERROR:',e); log('Menu: '+str(e))
def main():
    if os.geteuid()!=0: return bridge()
    ap=argparse.ArgumentParser(prog='topiko-backup-server',description='TopikoBackup destination manager'); ap.add_argument('--version',action='version',version=VERSION); sp=ap.add_subparsers(dest='cmd')
    p=sp.add_parser('setup'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('init'); p.add_argument('--storage',default='/backups'); p.add_argument('--cleanup',default='03:00'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('register'); p.add_argument('--file',help='Noninteractive JSON source registration'); p.add_argument('--advanced',action='store_true')
    p=sp.add_parser('update'); p.add_argument('file'); p.add_argument('sha256')
    p=sp.add_parser('check-updates'); p.add_argument('--quiet',action='store_true')
    p=sp.add_parser('trust-release-key'); p.add_argument('file')
    sp.add_parser('update-github'); sp.add_parser('rollback')
    for cmd in ('list','verify','enable','disable','config'):
        p=sp.add_parser(cmd); p.add_argument('source')
    p=sp.add_parser('export'); p.add_argument('source'); p.add_argument('filename'); p.add_argument('destination')
    for cmd in ('status','logs','repair','maintenance','monitor','fingerprint','daemon','uninstall'): sp.add_parser(cmd)
    a=ap.parse_args(ARGS); os.umask(0o077)
    if a.cmd is None:
        if not CONF.exists(): setup(argparse.Namespace(skip_packages=False))
        else: menu()
    elif a.cmd=='setup': setup(a)
    elif a.cmd=='init': install_base(a.skip_packages); ssh_service(); initialize(a.storage,a.cleanup); host_fingerprint()
    elif a.cmd=='register': register(load(a.file) if a.file else source_prompt(a.advanced))
    elif a.cmd=='config': register(source_prompt(True,source(a.source)))
    elif a.cmd=='check-updates': check_updates(quiet=a.quiet,force=not a.quiet)
    elif a.cmd=='trust-release-key': trust_release_key(a.file)
    elif a.cmd=='update-github': github_update()
    elif a.cmd=='rollback': rollback()
    elif a.cmd=='status': status()
    elif a.cmd=='logs': show_logs()
    elif a.cmd=='list': show_list(a.source)
    elif a.cmd=='verify': verify(a.source)
    elif a.cmd=='export': export(a.source,a.filename,a.destination)
    elif a.cmd=='enable': set_disabled(a.source,False)
    elif a.cmd=='disable': set_disabled(a.source,True)
    elif a.cmd=='maintenance': maintenance()
    elif a.cmd=='monitor': monitor(); background_check()
    elif a.cmd=='fingerprint': host_fingerprint()
    elif a.cmd=='daemon': daemon()
    elif a.cmd=='repair': repair()
    elif a.cmd=='update': apply_update(a.file,a.sha256)
    elif a.cmd=='uninstall': uninstall()
    return 0

if __name__=='__main__':
    try:
        sys.exit(main() or 0)
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(1)
    except Exception as e:
        # Never expose a Python traceback or local state to an upload account.
        if os.geteuid()==0:
            print('ERROR: '+str(e),file=sys.stderr)
        else:
            print('TopikoBackup request rejected.',file=sys.stderr)
        sys.exit(1)

__TOPIKO_PY__
)" "$0" "$@"
