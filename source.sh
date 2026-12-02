#!/bin/sh
# TOPIKO_ROLE=client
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
ROLE='client'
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

def apply_update(path,digest):
    with lock(STATE/'update.lock',False): update_local(path,digest)
def rollback():
    with lock(STATE/'update.lock',False): rollback_local()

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

PROFILES=BASE/'profiles'
DEFAULT={'paths':[],'excludes':[],'destinations':[],'interval':60,'cron':'','compression':'zstd','level':3,'threads':2,'databases':[],'age_recipient':'','nice':10,'io_idle':True,'speed_kib':0,'ssh_timeout':30,'job_timeout':7200,'retries':3,'retry_delay':60,'keep_local':False,'local_days':7,'failed_hours':48,'temp_dir':str(STATE/'tmp'),'min_free':10,'telegram':{},'verify_archive':True,'enabled':True}

def paths_input(label,old=None,required=False):
    import readline,glob
    old=old or []
    print(label+' (absolute paths, TAB completion; blank to finish).')
    if old and yn('Keep current paths: '+', '.join(old),True): return old
    out=[]
    def complete(text,state):
        matches=glob.glob(text+'*'); matches.sort()
        matches=[x+('/' if os.path.isdir(x) and not x.endswith('/') else '') for x in matches]
        return matches[state] if state<len(matches) else None
    prev=readline.get_completer(); delimiters=readline.get_completer_delims()
    readline.set_completer(complete); readline.set_completer_delims(''); readline.parse_and_bind('tab: complete')
    try:
        while True:
            v=input('  Path: ')
            if not v:
                if required and not out: print('Add at least one path.'); continue
                return out
            try:
                v=validate_path(v,required)
                if v not in out: out.append(v)
            except Error as e: print(e)
    finally: readline.set_completer(prev); readline.set_completer_delims(delimiters)

def validate_path(v,required=True):
    if not isinstance(v,str) or not v.startswith('/') or any(c in v for c in ('\x00','\n','\r')) or '..' in Path(v).parts: raise Error('Enter an absolute path without .. or control characters.')
    v=os.path.normpath(v)
    if required and not os.path.lexists(v): raise Error('Path does not exist: '+v)
    return v

def dest_validate(d):
    if not isinstance(d,dict): raise Error('Invalid destination.')
    return {'host':host(d.get('host','')),'port':integer(d.get('port',22),1,65535),'user':username(d.get('user','')),'fingerprint':fp_validate(d.get('fingerprint',''))}
def dest_id(d): return hashlib.sha256(json.dumps(d,sort_keys=True).encode()).hexdigest()[:20]
def db_validate(d):
    if not isinstance(d,dict): raise Error('Invalid database config.')
    kind=choice(d.get('type',''),['mysql','postgresql','sqlite']); name=d.get('name','')
    if kind=='sqlite': name=validate_path(name)
    elif name!='all' and (not isinstance(name,str) or not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}',name)): raise Error('Invalid database name; use all or a simple database identifier.')
    return {'type':kind,'name':name}
def config_validate(c,check_paths=True):
    if not isinstance(c,dict): raise Error('Expected JSON object.')
    if set(c)-set(DEFAULT)-{'name'}: raise Error('Unknown config fields: '+', '.join(sorted(set(c)-set(DEFAULT)-{'name'})))
    c=dict(DEFAULT,**c); c['name']=ident(c.get('name',''))
    for key in ('paths','excludes','destinations','databases'):
        if not isinstance(c[key],list): raise Error(key+' must be a list.')
    c['paths']=list(dict.fromkeys(validate_path(x,check_paths) for x in c['paths'])); c['excludes']=[validate_path(x,False) for x in c['excludes']]
    c['destinations']=[dest_validate(x) for x in c['destinations']]; c['databases']=[db_validate(x) for x in c['databases']]
    if not c['paths'] and not c['databases']: raise Error('Select at least one path or database.')
    if not c['destinations'] or len(c['destinations'])>10 or len({dest_id(x) for x in c['destinations']})!=len(c['destinations']): raise Error('Configure 1–10 distinct destinations.')
    c['compression']=choice(c['compression'],list(FORMATS)); ext,flags,lo,hi,df=FORMATS[c['compression']]
    for k,a,b in [('level',lo,hi),('threads',1,32),('interval',1,525600),('nice',0,19),('speed_kib',0,10**9),('ssh_timeout',5,300),('job_timeout',60,86400),('retries',1,10),('retry_delay',0,3600),('local_days',1,3650),('failed_hours',1,720),('min_free',1,90)]: c[k]=integer(c[k],a,b)
    for k in ('enabled','io_idle','keep_local','verify_archive'): c[k]=boolean(c[k])
    c['cron']=cron_expr(c['cron']) if c['cron'] else ''
    c['temp_dir']=validate_path(c['temp_dir'],False)
    if not isinstance(c['age_recipient'],str) or (c['age_recipient'] and not re.fullmatch(r'age1[0-9a-z]{58}',c['age_recipient'])): raise Error('Use an age X25519 public recipient (age1...).')
    c['telegram']=validate_telegram(c['telegram'])
    return c

def pdir(name): return PROFILES/ident(name)
def state_dir(name): return private_dir(private_dir(STATE/'profiles')/ident(name))
def get_profile(name): return config_validate(load(pdir(name)/'config.json'),False)
def names(): return sorted(p.name for p in PROFILES.glob('*') if p.is_dir() and ID_RE.fullmatch(p.name) and (p/'config.json').is_file())
def key_path(name): return pdir(name)/'id_ed25519'
def ensure_key(name):
    p=private_dir(private_dir(PROFILES)/ident(name)); key=key_path(name)
    if not key.exists():
        if not exists('ssh-keygen'): raise Error('ssh-keygen missing. Run setup to install prerequisites.')
        run(['ssh-keygen','-q','-t','ed25519','-N','','-C','topiko-backup:'+name,'-f',key]); key.chmod(0o600)
    elif not Path(str(key)+'.pub').exists():
        atomic(Path(str(key)+'.pub'),run(['ssh-keygen','-y','-f',key],stdout=subprocess.PIPE).stdout,0o644)
    return Path(str(key)+'.pub').read_text().strip()
def pin_destination(name,d):
    p=pdir(name)/('known_hosts.'+dest_id(d)); expected=d['fingerprint']
    alias=d['host'] if d['port']==22 else '[%s]:%d'%(d['host'],d['port'])
    if p.exists():
        fields=p.read_text().split();
        if len(fields)==3 and fields[0]==alias and fingerprint(' '.join(fields[1:]))==expected: return p
        raise Error('Existing pin is inconsistent; investigate before replacing.')
    scan=run(['ssh-keyscan','-T','10','-t','ed25519','-p',d['port'],d['host']],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,timeout=25).stdout.decode()
    for line in scan.splitlines():
        fields=line.split()
        if len(fields)==3 and fields[1]=='ssh-ed25519' and fingerprint(' '.join(fields[1:]))==expected:
            atomic(p,alias+' '+public_key(' '.join(fields[1:]))+'\n'); return p
    raise Error('SSH host fingerprint mismatch. No trust established.')
def dest_prompt(name,old=None):
    old=old or {}; h=ask('Destination IP / hostname',old.get('host'),host); port=num('SSH port',old.get('port',22),1,65535)
    user=ask('SSH username',old.get('user',default_user(name)),username)
    print('\n[DESTINATION terminal] Run: sudo topiko-backup-server fingerprint')
    print('If not installed: ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub')
    print('Copy ONLY SHA256:... from the DESTINATION, not the source ssh-ed25519 key.')
    fp=ask('Verified destination SSH host fingerprint (SHA256:...)',old.get('fingerprint'),fp_validate)
    return dict(host=h,port=port,user=user,fingerprint=fp)
def prompt_config(name,advanced,old=None):
    c=dict(DEFAULT,**(old or {})); c['name']=name
    c['paths']=paths_input('Backup paths',c['paths'],required=not advanced)
    c['interval']=num('Backup interval in minutes',c['interval'],1,525600)
    ds=c['destinations']; c['destinations']=[dest_prompt(name,ds[0] if ds else None)]
    if not advanced and len(ds)>1: c['destinations']+=ds[1:]
    if advanced:
        if yn('Multiple destinations',len(ds)>1):
            for i in range(1,10):
                if not yn('Add another destination',i<len(ds)): break
                c['destinations'].append(dest_prompt(name,ds[i] if i<len(ds) else None))
        c['excludes']=paths_input('Excluded paths',c['excludes'])
        c['compression']=ask('Compression (zstd/gzip/bzip2/xz/none)',c['compression'],lambda v:choice(v,list(FORMATS)))
        _,_,lo,hi,df=FORMATS[c['compression']]; c['level']=num('Compression level',c['level'] if lo<=c['level']<=hi else df,lo,hi) if hi else 0
        if c['compression'] in ('zstd','xz'): c['threads']=num('Compression threads',c['threads'],1,32)
        dbs=c['databases']; c['databases']=[]
        if yn('Database backup',bool(dbs)):
            for i in range(30):
                if i and not yn('Add another database',i<len(dbs)): break
                d=dbs[i] if i<len(dbs) else {}; k=ask('Database type (mysql/postgresql/sqlite)',d.get('type','mysql'),lambda v:choice(v,['mysql','postgresql','sqlite']))
                v=ask('Absolute SQLite file' if k=='sqlite' else 'Database name (all = all databases)',d.get('name') if k=='sqlite' else d.get('name','all'))
                c['databases'].append(db_validate({'type':k,'name':v}))
        if yn('Encrypt backups with age',bool(c['age_recipient'])): c['age_recipient']=ask('Offline age public recipient',c['age_recipient'] or None)
        else: c['age_recipient']=''
        c['nice']=num('CPU nice priority',c['nice'],0,19); c['io_idle']=yn('Idle disk I/O priority',c['io_idle'])
        c['speed_kib']=num('Upload KiB/s (0 = unlimited)',c['speed_kib'],0,10**9)
        c['ssh_timeout']=num('SSH connection timeout (seconds)',c['ssh_timeout'],5,300); c['job_timeout']=num('Operation timeout (seconds)',c['job_timeout'],60,86400)
        c['retries']=num('Retry attempts (total)',c['retries'],1,10); c['retry_delay']=num('Retry delay (seconds)',c['retry_delay'],0,3600)
        c['keep_local']=yn('Keep local backups after successful upload',c['keep_local'])
        if c['keep_local']: c['local_days']=num('Local backup retention days',c['local_days'],1,3650)
        c['failed_hours']=num('Failed backup retention hours',c['failed_hours'],1,720)
        c['temp_dir']=ask('Temporary directory',c['temp_dir'],lambda v:validate_path(v,False)); c['min_free']=num('Minimum free disk percent',c['min_free'],1,90)
        c['telegram']=telegram_prompt(c['telegram']); c['verify_archive']=yn('Verify archive before sending',c['verify_archive'])
        c['cron']=ask('Five-field cron expression (calendar schedule, not elapsed interval)',c['cron'] or '0 * * * *',cron_expr) if yn('Use custom cron schedule',bool(c['cron'])) else ''
    return config_validate(c)
def check_tools(c):
    tools=['ssh','ssh-keygen','ssh-keyscan','tar']
    if c['compression']!='none': tools.append(c['compression'])
    if c['age_recipient']: tools.append('age')
    for d in c['databases']:
        if d['type']=='mysql' and not (exists('mariadb-dump') or exists('mysqldump')): raise Error('Install mariadb-dump or mysqldump; configure root option file/socket authentication.')
        if d['type']=='postgresql': tools += ['pg_dump','pg_dumpall','runuser']
    missing=[t for t in tools if not exists(t)]
    if missing: raise Error('Missing tools: '+', '.join(missing)+'. Install the matching distribution packages and retry.')
def cron_write():
    lines=['# Managed by TopikoBackup; do not edit.','SHELL=/bin/sh','PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin','* * * * * root '+str(BIN)+' tick >/dev/null 2>&1']
    for n in names():
        c=get_profile(n)
        if c['enabled'] and c['cron']: lines.append(c['cron']+' root '+str(BIN)+' run --scheduled --profile '+n+' >/dev/null 2>&1')
    atomic(CRON,'\n'.join(lines)+'\n',0o644)
def install_config(c,pin=True):
    check_tools(c); n=c['name']; ensure_key(n); secure_path(c['temp_dir']); state_dir(n)
    if pin:
        for d in c['destinations']: pin_destination(n,d)
    with lock(STATE/'config.lock'):
        with lock(state_dir(n)/'run.lock',False): save(pdir(n)/'config.json',c)
        cron_write()

def ssh_cmd(n,d,c):
    kh=pin_destination(n,d)
    return ['ssh','-F','/dev/null','-T','-p',str(d['port']),'-l',d['user'],'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','IdentityAgent=none','-o','IdentityFile='+str(key_path(n)),'-o','StrictHostKeyChecking=yes','-o','UserKnownHostsFile='+str(kh),'-o','GlobalKnownHostsFile=/dev/null','-o','HostKeyAlgorithms=ssh-ed25519','-o','ClearAllForwardings=yes','-o','ForwardAgent=no','-o','PasswordAuthentication=no','-o','KbdInteractiveAuthentication=no','-o','ConnectTimeout='+str(c['ssh_timeout']),'-o','ServerAliveInterval=15','-o','ServerAliveCountMax=3','--',d['host'],PROTOCOL]
def exchange(c,d,meta=None,payload=None):
    cmd=ssh_cmd(c['name'],d,c)
    with tempfile.TemporaryFile() as err:
        p=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=err,start_new_session=True)
        timer=threading.Timer(c['job_timeout'] if meta else 60,p.kill); timer.daemon=True; timer.start()
        try:
            send_line(p.stdin,meta or {'op':'ping','version':1}); reply=json_line(p.stdout)
            if reply.get('status')=='ready' and meta:
                with open(payload,'rb') as f: copy_exact(f,p.stdin,meta['size'],c['speed_kib']*1024)
                p.stdin.close(); reply=json_line(p.stdout)
            else: p.stdin.close()
            rc=p.wait(timeout=15)
            if reply.get('status')!='ok' or rc: raise Error(str(reply.get('error','SSH receiver rejected request'))[:300])
            if meta and (reply.get('job')!=meta['job'] or reply.get('sha256')!=meta['sha256'] or reply.get('size')!=meta['size']): raise Error('Invalid receipt from destination.')
            return reply
        except Exception as e:
            err.seek(0); detail=err.read(1000).decode(errors='replace').strip()
            raise Error(str(e)+(' | '+detail if detail else ''))
        finally:
            timer.cancel()
            if p.poll() is None: p.kill(); p.wait()
            for f in (p.stdin,p.stdout):
                if not f.closed: f.close()
def test(c):
    for d in c['destinations']:
        r=exchange(c,d); print('OK:',d['user']+'@'+d['host'],r.get('source',''))

def free_budget(p,percent):
    u=shutil.disk_usage(p); return max(0,u.free-u.total*percent//100)
def capture_file(cmd,dst,c,env=None):
    budget=free_budget(dst.parent,c['min_free'])
    if budget<=0: raise Error('Insufficient local disk space.')
    with tempfile.TemporaryFile() as err, open(dst,'xb') as f:
        p=subprocess.Popen([str(x) for x in cmd],stdout=subprocess.PIPE,stderr=err,env=env,start_new_session=True)
        def stop():
            try: os.killpg(p.pid,signal.SIGKILL)
            except ProcessLookupError: pass
        t=threading.Timer(c['job_timeout'],stop); t.daemon=True; t.start()
        try:
            total=0
            for b in iter(lambda:p.stdout.read(MIB),b''):
                total+=len(b)
                if total>budget or free_budget(dst.parent,c['min_free'])<len(b): raise Error('Local disk reserve reached.')
                f.write(b)
            if p.wait()!=0:
                err.seek(0); raise Error('Command failed: '+str(cmd[0])+': '+err.read(1200).decode(errors='replace'))
            f.flush(); os.fsync(f.fileno())
        finally:
            t.cancel()
            if p.poll() is None: stop(); p.wait()
            p.stdout.close()
def dump_databases(c,work):
    if not c['databases']: return False
    folder=private_dir(work/'.topiko-database')
    for i,d in enumerate(c['databases']):
        k,n=d['type'],d['name']; target=folder/('%02d-%s.sql'%(i+1,k))
        if k=='mysql':
            exe='mariadb-dump' if exists('mariadb-dump') else 'mysqldump'; cmd=[exe,'--single-transaction','--quick','--routines','--events','--triggers']+(['--all-databases'] if n=='all' else ['--databases',n])
            capture_file(cmd,target,c)
        elif k=='postgresql':
            cmd=['runuser','-u','postgres','--']+(['pg_dumpall'] if n=='all' else ['pg_dump','--dbname='+n]); capture_file(cmd,target,c)
        else:
            # SQLite online backup API (read-only connection, consistent snapshot).
            import sqlite3
            if free_budget(folder,c['min_free'])<Path(n).stat().st_size: raise Error('Insufficient SQLite backup space.')
            target=target.with_suffix('.sqlite3'); src=sqlite3.connect(Path(n).as_uri()+'?mode=ro',uri=True); dst=sqlite3.connect(str(target)); start=time.monotonic()
            def progress(status,remaining,total):
                if time.monotonic()-start>c['job_timeout'] or free_budget(folder,c['min_free'])<=0: raise Error('SQLite backup timeout or disk reserve reached.')
            try: src.backup(dst,pages=128,progress=progress,sleep=.1)
            finally: dst.close(); src.close()
    return True

def archive(c,work):
    ext,flags,*_=FORMATS[c['compression']]; out=work/('payload.'+ext)
    hasdb=dump_databases(c,work); env=dict(os.environ); env.pop('TAR_OPTIONS',None)
    for k in ('GZIP','BZIP2','BZIP','XZ_OPT','XZ_DEFAULTS','ZSTD_CLEVEL','ZSTD_NBTHREADS'): env.pop(k,None)
    k=c['compression']; l=c['level']; threads=c['threads']
    if k=='zstd': env.update(ZSTD_CLEVEL=str(l),ZSTD_NBTHREADS=str(threads))
    elif k=='gzip': env['GZIP']='-'+str(l)
    elif k=='bzip2': env['BZIP2']='-'+str(l)
    elif k=='xz': env['XZ_OPT']='-'+str(l)+' -T'+str(threads)
    cmd=['nice','-n',c['nice']]
    if c['io_idle'] and exists('ionice'): cmd+=['ionice','-c','3']
    cmd+=['tar','--create','--file=-','--acls','--xattrs','--selinux','--numeric-owner','--sparse','--xattrs-include=*','--anchored','--no-wildcards']+flags
    excluded=set(c['excludes']+['/proc','/sys','/dev','/run',str(STATE),str(BASE),str(c['temp_dir']),str(LOG)])
    for x in sorted(excluded):
        if x=='/': raise Error('Cannot exclude root.')
        r=x.lstrip('/'); cmd+=['--exclude='+r,'--exclude=./'+r]
    selected=[]
    for p in c['paths']:
        if not os.path.lexists(p): raise Error('Backup path no longer exists: '+p)
        if any(p==x or p.startswith(x.rstrip('/')+'/') for x in excluded): raise Error('Selected path is excluded or is TopikoBackup private state: '+p)
        selected.append(p.lstrip('/') or '.')
    cmd+=['-C','/']
    # Prefix ./ so names beginning with '-' cannot be interpreted as switches.
    cmd+=['./'+p if p!='.' else '.' for p in selected]
    if hasdb: cmd+=['-C',str(work),'./.topiko-database']
    capture_file(cmd,out,c,env)
    if c['verify_archive']:
        run(['tar','-t','-f',out]+flags,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=c['job_timeout'])
    if c['age_recipient']:
        encrypted=work/(out.name+'.age'); capture_file(['age','-r',c['age_recipient'],out],encrypted,c); out.unlink(); out=encrypted; ext+='.age'
    return out,ext

def pending_dir(c): return private_dir(state_dir(c['name'])/'pending')
def local_dir(c): return private_dir(state_dir(c['name'])/'local')
def make_job(c):
    parent=secure_path(c['temp_dir']); work=Path(tempfile.mkdtemp(prefix='topiko-job-',dir=parent)); job=uuid.uuid4().hex; p=pending_dir(c)/job
    try:
        out,ext=archive(c,work); size=out.stat().st_size; digest=sha(out)
        private_dir(p); target=p/('payload.'+ext)
        if out.stat().st_dev==p.stat().st_dev: os.replace(out,target)
        else:
            if free_budget(p,c['min_free'])<size: raise Error('Insufficient pending disk space.')
            shutil.copyfile(out,target); target.chmod(0o600)
            with open(target,'rb') as f: os.fsync(f.fileno())
        meta={'op':'upload','version':1,'job':job,'sha256':digest,'size':size,'format':ext}
        save(p/'job.json',{'header':meta,'created':time.time(),'remaining':[dest_id(d) for d in c['destinations']]}); fsync_dir(p); return p
    except Exception:
        if p.exists(): shutil.rmtree(p)
        raise
    finally: shutil.rmtree(work,ignore_errors=True)
def purge_local(c):
    for path in (pending_dir(c),local_dir(c)):
        for p in path.iterdir():
            if not p.is_dir() or p.is_symlink() or not JOB_RE.fullmatch(p.name): continue
            try: j=load(p/'job.json'); age=time.time()-j['created']
            except Exception: age=time.time()-p.stat().st_mtime
            maxage=c['failed_hours']*3600 if path==pending_dir(c) else c['local_days']*86400
            if age>maxage: shutil.rmtree(p); log(c['name']+' expired local job '+p.name)
    # Stale working directories (e.g. power loss) are removed only while older than timeout + 48 h.
    parent=secure_path(c['temp_dir'])
    for p in parent.glob('topiko-job-*'):
        if re.fullmatch(r'topiko-job-[a-z0-9_]{8}',p.name) and p.is_dir() and not p.is_symlink() and time.time()-p.stat().st_mtime>max(86400*2,c['job_timeout']*2): shutil.rmtree(p,ignore_errors=True)
def deliver(c,p):
    j=load(p/'job.json'); m=j['header']; payload=p/('payload.'+m['format'])
    if payload.stat().st_size!=m['size'] or sha(payload)!=m['sha256']: raise Error('Pending archive integrity failure: '+p.name)
    targets={dest_id(d):d for d in c['destinations']}; failures=[]
    for did in list(j['remaining']):
        if did not in targets: failures.append('Destination changed; pending job needs original destination or expiry'); continue
        d=targets[did]; error=''
        for attempt in range(c['retries']):
            try:
                exchange(c,d,m,payload); j['remaining'].remove(did); save(p/'job.json',j); log(c['name']+' upload verified '+d['host']+' '+m['job']); error=''; break
            except Exception as e:
                error=str(e); log(c['name']+' attempt %d failed: %s'%(attempt+1,error))
                if attempt+1<c['retries']: time.sleep(c['retry_delay'])
        if error: failures.append(d['host']+': '+error)
    if failures: raise Error('; '.join(failures))
    if c['keep_local']: os.replace(p,local_dir(c)/p.name)
    else: shutil.rmtree(p)
    return m

def execute(n,scheduled=False,retry_only=False):
    c=get_profile(n); sd=state_dir(n)
    with lock(sd/'run.lock',False):
        c=get_profile(n)
        if scheduled and not c['enabled']: return
        if scheduled and not c['cron']:
            last=load(sd/'state.json').get('last_attempt',0) if (sd/'state.json').exists() else 0
            if time.time()-last<c['interval']*60: return
        st=load(sd/'state.json') if (sd/'state.json').exists() else {}; st['last_attempt']=time.time(); st['status']='running'; save(sd/'state.json',st)
        try:
            check_tools(c); purge_local(c); pending=sorted((p for p in pending_dir(c).iterdir() if p.is_dir() and JOB_RE.fullmatch(p.name) and (p/'job.json').is_file()),key=lambda p:p.stat().st_mtime)
            if pending:
                for p in pending: m=deliver(c,p)
            elif retry_only:
                print('No pending backups.'); st['status']='idle'; save(sd/'state.json',st); return
            else: m=deliver(c,make_job(c))
            st.update(status='success',last_success=now(),size=m['size'],sha256=m['sha256']); save(sd/'state.json',st)
            msg='TopikoBackup SUCCESS | '+n+' | '+str(m['size'])+' bytes | SHA256 verified'; print(msg); log(msg)
            if c['telegram'].get('success'): notify(c['telegram'],msg)
        except Exception as e:
            st.update(status='failed',error=str(e)[:1000]); save(sd/'state.json',st); msg='TopikoBackup FAILED | '+n+' | '+str(e); log(msg); notify(c['telegram'],msg); raise

def setup(args,edit=False):
    if not edit: install_base(args.skip_packages)
    private_dir(PROFILES); header('SOURCE SETUP | machine whose data is backed up'); advanced=menu_mode(); n=ask('Backup/profile name',getattr(args,'profile',None) or default_id(),ident)
    old=get_profile(n) if n in names() else None
    if old and not yn('Edit existing profile',True): return
    print('\n[1/3 SOURCE] Copy the ENTIRE public key line below (starts ssh-ed25519):\n'+ensure_key(n))
    print('[2/3 DESTINATION] In a second terminal run: sudo topiko-backup-server register')
    print('If not installed yet: sudo bash destination.sh setup, then choose register.')
    print('Source name:',n,'| Suggested destination SSH user:',default_user(n))
    print('Paste the public key into Source ED25519 public key. Never copy id_ed25519 (private).')
    print('[3/3 SOURCE] Return here, finish settings and enter destination SHA256 fingerprint when asked.')
    print('Tip: public key can be shown again: sudo topiko-backup key --profile '+n)
    c=prompt_config(n,advanced,old)
    if c['age_recipient'] and not exists('age') and yn('Install age using package manager',True): packages(['age'])
    install_config(c); print('Configuration saved. Automatic schedule installed.')
    try: test(c)
    except Exception as e:
        print('Connection test failed:',e,'\nIf Permission denied: check destination registration, SSH username and public key.')
        print('On DESTINATION: sudo topiko-backup-server status')
        print('On SOURCE after registration: sudo topiko-backup test --profile '+n)
        print('Automatic schedule is installed; scheduled runs may fail until connection works.'); return
    if yn('Run first backup now',True): execute(n)
def select_profile(value=None):
    ns=names()
    if value: return ident(value)
    if len(ns)==1: return ns[0]
    if not ns: raise Error('No profiles. Run setup first.')
    print('Profiles:',', '.join(ns)); return ask('Profile',ns[0],lambda v:choice(v,ns))
def status():
    for n in names():
        c=get_profile(n); p=state_dir(n)/'state.json'; s=load(p) if p.exists() else {}
        print(n, '|', 'Enabled' if c['enabled'] else 'Disabled','|',c['cron'] or str(c['interval'])+' min','|',s.get('status','never run'),'| Last success:',s.get('last_success','-'))
def edit_fields(n,field):
    c=get_profile(n)
    if field=='paths': c['paths']=paths_input('Backup paths',c['paths'],not c['databases'])
    elif field=='schedule':
        c['interval']=num('Backup interval in minutes',c['interval'],1,525600); c['cron']=ask('Cron expression',c['cron'] or '0 * * * *',cron_expr) if yn('Custom cron',bool(c['cron'])) else ''
    elif field=='dest':
        print('Public key:',ensure_key(n)); c['destinations'][0]=dest_prompt(n,c['destinations'][0])
    else: c=prompt_config(n,True,c)
    install_config(config_validate(c))
def repair():
    install_base(False); private_dir(PROFILES)
    for n in names():
        c=get_profile(n); check_tools(c);
        if not key_path(n).exists(): raise Error('Private key missing for '+n+'; generate a new key and re-register it on the destination.')
        ensure_key(n); secure_path(c['temp_dir']); state_dir(n)
        for d in c['destinations']: pin_destination(n,d)
    cron_write(); print('Local installation repaired. Run test to validate each remote endpoint.')
def restore(args):
    # Deliberately safe staging restore: only regular files/directories, no links/devices/ownership changes.
    archive_path=Path(args.archive).resolve(); target=Path(args.target)
    if not target.is_absolute() or target.exists() or target.is_symlink(): raise Error('Restore target must be a new absolute directory.')
    secure_path(target); source=archive_path; work=None
    try:
        if source.name.endswith('.age'):
            if not args.identity: raise Error('Encrypted archive requires offline age identity; prefer a separate recovery machine.')
            work=Path(tempfile.mkdtemp(prefix='topiko-restore-',dir=target)); source=work/'decoded'; run(['age','-d','-i',args.identity,'-o',source,archive_path])
        # tarfile supports gzip/bzip2/xz; zstd is streamed through external program on Python <3.14.
        is_zst=archive_path.name.removesuffix('.age').endswith('.zst') if hasattr(str,'removesuffix') else archive_path.name.replace('.age','').endswith('.zst')
        proc=subprocess.Popen(['zstd','-dc','--',str(source)],stdout=subprocess.PIPE) if is_zst else None
        skipped=0; extracted=0
        try:
            with tarfile.open(fileobj=proc.stdout,mode='r|') if proc else tarfile.open(source,mode='r|*') as tar:
                for member in tar:
                    parts=pathlib.PurePosixPath(member.name).parts
                    if member.name.startswith('/') or '..' in parts: raise Error('Unsafe archive path.')
                    parts=[x for x in parts if x not in ('.','')]
                    if not parts: continue
                    rel='/'.join(parts)
                    if args.member and not any(rel==x or rel.startswith(x.rstrip('/')+'/') for x in args.member): continue
                    dest=target.joinpath(*parts)
                    if member.isdir(): dest.mkdir(parents=True,exist_ok=True,mode=0o700)
                    elif member.isfile():
                        dest.parent.mkdir(parents=True,exist_ok=True,mode=0o700)
                        if member.size>free_budget(target,5): raise Error('Restore disk reserve reached.')
                        with tar.extractfile(member) as a, open(dest,'xb') as b: shutil.copyfileobj(a,b,MIB)
                        dest.chmod(member.mode&0o700); extracted+=1
                    else: skipped+=1
            if proc and proc.wait(timeout=15)!=0: raise Error('ZSTD decompression failed.')
        finally:
            if proc and proc.poll() is None: proc.kill(); proc.wait()
        print('Staged %d regular files; skipped %d links/special entries. Original ownership/ACLs not applied.'%(extracted,skipped))
    finally:
        if work: shutil.rmtree(work,ignore_errors=True)
def uninstall():
    if not yn('Disable cron and remove executable? Configuration and local backups are retained',False): return
    CRON.unlink(missing_ok=True); BIN.unlink(missing_ok=True); print('Uninstalled; retained',BASE,STATE)
def menu():
    while True:
        header('SOURCE MANAGER | sends backups'); status(); update_notice(); print('1 Run backup now\n2 Backup paths\n3 Backup schedule\n4 Destination settings\n5 Advanced settings\n6 Status & logs\n7 Test connection\n8 Add profile\n9 Enable/disable profile\n10 Diagnose & repair\n11 Retry pending\n12 Restore (safe staging)\n13 Updates / rollback\n14 Uninstall\n0 Exit')
        opt=ask('Select option','0')
        try:
            if opt=='0': return
            if opt in ('1','2','3','4','5','7','9','11'):
                n=select_profile()
                if opt=='1': execute(n)
                elif opt=='11': execute(n,retry_only=True)
                elif opt=='7': test(get_profile(n))
                elif opt=='9':
                    c=get_profile(n); c['enabled']=not c['enabled']; install_config(c,pin=False); print('Enabled:',c['enabled'])
                else: edit_fields(n,{'2':'paths','3':'schedule','4':'dest','5':'advanced'}[opt])
            elif opt=='6': status(); show_logs()
            elif opt=='8': setup(argparse.Namespace(skip_packages=True,profile=None),True)
            elif opt=='10': repair()
            elif opt=='12': restore(argparse.Namespace(archive=ask('Local archive'),target=ask('New absolute restore directory'),identity=ask('Age identity (optional)',blank=True),member=[]))
            elif opt=='13':
                if update_menu(): return
            elif opt=='14': uninstall(); return
            else: print('Invalid option.')
        except Exception as e: print('ERROR:',e); log('Menu: '+str(e))
def main():
    ap=argparse.ArgumentParser(prog='topiko-backup',description='TopikoBackup SOURCE manager (sends backups)'); ap.add_argument('--version',action='version',version=VERSION); sp=ap.add_subparsers(dest='cmd')
    s=sp.add_parser('setup'); s.add_argument('--skip-packages',action='store_true'); s.add_argument('--profile')
    for x in ('run','retry','test','config','enable','disable','key','export-config'):
        p=sp.add_parser(x); p.add_argument('--profile')
        if x=='run': p.add_argument('--scheduled',action='store_true',help=argparse.SUPPRESS)
    p=sp.add_parser('configure',help='Noninteractive JSON profile install'); p.add_argument('file'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('update'); p.add_argument('file'); p.add_argument('sha256')
    p=sp.add_parser('check-updates'); p.add_argument('--quiet',action='store_true')
    p=sp.add_parser('trust-release-key'); p.add_argument('file')
    sp.add_parser('update-github'); sp.add_parser('rollback')
    p=sp.add_parser('restore'); p.add_argument('archive'); p.add_argument('target'); p.add_argument('--identity'); p.add_argument('--member',action='append',default=[])
    for x in ('status','logs','repair','tick','uninstall'): sp.add_parser(x)
    a=ap.parse_args(ARGS); require_root(); os.umask(0o077)
    if a.cmd is None:
        if not BIN.exists() or not names(): setup(argparse.Namespace(skip_packages=False,profile=None))
        else: menu()
    elif a.cmd=='setup': setup(a)
    elif a.cmd=='configure': install_base(a.skip_packages); private_dir(PROFILES); install_config(config_validate(load(a.file))); print('Public key:',ensure_key(load(a.file)['name']))
    elif a.cmd=='tick':
        background_check()
        # Cron dispatcher supports any positive minute interval, without modulo-hour surprises.
        for n in names():
            try:
                c=get_profile(n)
                if c['enabled'] and not c['cron']:
                    p=state_dir(n)/'state.json'; s=load(p) if p.exists() else {}
                    if time.time()-s.get('last_attempt',0)>=c['interval']*60:
                        subprocess.Popen([str(BIN),'run','--scheduled','--profile',n],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
            except Exception as e: log('Dispatcher '+n+': '+str(e))
    elif a.cmd in ('run','retry','test','config','enable','disable','key','export-config'):
        n=select_profile(a.profile) if a.cmd!='key' or (not a.profile and names()) else ident(a.profile or default_id())
        if a.cmd=='key': print(ensure_key(n))
        elif a.cmd=='run': execute(n,scheduled=a.scheduled)
        elif a.cmd=='retry': execute(n,retry_only=True)
        elif a.cmd=='test': test(get_profile(n))
        elif a.cmd=='config': edit_fields(n,'advanced')
        elif a.cmd=='export-config':
            c=get_profile(n); c['telegram']={}; print(json.dumps(c,indent=2))
        else:
            c=get_profile(n); c['enabled']=a.cmd=='enable'; install_config(c,pin=False)
    elif a.cmd=='check-updates': check_updates(quiet=a.quiet,force=not a.quiet)
    elif a.cmd=='trust-release-key': trust_release_key(a.file)
    elif a.cmd=='update-github': github_update()
    elif a.cmd=='rollback': rollback()
    elif a.cmd=='status': status()
    elif a.cmd=='logs': show_logs()
    elif a.cmd=='repair': repair()
    elif a.cmd=='update': apply_update(a.file,a.sha256)
    elif a.cmd=='restore': restore(a)
    elif a.cmd=='uninstall': uninstall()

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
