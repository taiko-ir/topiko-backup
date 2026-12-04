#!/bin/sh
# TOPIKO_ROLE=client
# TOPIKO_ROLE=server
# TopikoBackup 1.2.0 | MIT | Topiko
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
exec "$PYTHON" -I -c 'import sys; p=sys.argv[1]; b=open(p,"rb").read(); marker=b"__TOPIKO_PY__"; code=b.split(b"<<"+bytes([39])+marker+bytes([39])+b"\n",1)[1].split(b"\n"+marker+b"\n",1)[0]; exec(compile(code,p,"exec"))' "$0" "$@"
: <<'__TOPIKO_PY__'
import os, sys, pathlib, fcntl, stat, tempfile
from pathlib import Path
VERSION='1.2.0'
ROLE_FILE=Path('/etc/topiko-backup.role')
SOURCE_BIN=Path('/usr/local/sbin/topiko-backup')
DEST_BIN=Path('/usr/local/sbin/topiko-backup-server')
SOURCE_CONFIG=Path('/etc/topiko-backup')
DEST_CONFIG=Path('/etc/topiko-backup-server')
LIFECYCLE_FD=None

def remember_role():
    # Only an installed root operation may persist the choice.
    if ROLE_FILE.exists() and ROLE_FILE.read_text().strip()!=ROLE: raise RuntimeError('Conflicting installed role. Uninstall first.')
    atomic(ROLE_FILE,ROLE+'\n',0o600)

def ensure_alias():
    # Preserve the old destination executable path (restricted SSH login shell and systemd depend on it).
    if ROLE=='server':
        if SOURCE_BIN.is_symlink() and SOURCE_BIN.resolve()==DEST_BIN: return
        if SOURCE_BIN.exists() or SOURCE_BIN.is_symlink(): raise RuntimeError('Cannot create common command: existing source executable or conflicting path.')
        SOURCE_BIN.symlink_to(DEST_BIN)

def exclusive_lifecycle():
    if LIFECYCLE_FD is None: raise RuntimeError('Uninstall requires the administrative lifecycle lock.')
    try: fcntl.flock(LIFECYCLE_FD,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError:
        fcntl.flock(LIFECYCLE_FD,fcntl.LOCK_SH|fcntl.LOCK_NB)
        raise RuntimeError('Other TopikoBackup operations are running. Wait for them to finish, close other menus and retry.') from None

def downgrade_lifecycle():
    if LIFECYCLE_FD is not None: fcntl.flock(LIFECYCLE_FD,fcntl.LOCK_SH|fcntl.LOCK_NB)

def dispatch():
    global LIFECYCLE_FD
    argv=sys.argv[2:]; script=Path(sys.argv[1]); resolved=script.resolve()
    if os.geteuid()!=0:
        # Never dispatch any administrative code or trust role options from the restricted SSH identity.
        if argv!=['-c','topiko-upload-v1'] or os.environ.get('SSH_ORIGINAL_COMMAND')!='topiko-upload-v1':
            print('TopikoBackup request rejected.',file=sys.stderr); return 1
        return 'server'
    if argv==['--version']: print(VERSION); return 0
    explicit=None
    if '--role' in argv:
        i=argv.index('--role')
        if i+1>=len(argv) or argv[i+1] not in ('source','destination'): raise RuntimeError('Use --role source or --role destination.')
        explicit={'source':'client','destination':'server'}[argv[i+1]]; del argv[i:i+2]
    sys.argv[2:]=argv
    inferred=[]
    if ROLE_FILE.exists():
        st=ROLE_FILE.lstat()
        if not stat.S_ISREG(st.st_mode) or st.st_uid!=0 or st.st_mode&0o077: raise RuntimeError('Unsafe role file.')
        saved=ROLE_FILE.read_text().strip()
        if saved not in ('client','server'): raise RuntimeError('Invalid saved role.')
        inferred.append(saved)
    # Existing v1.0.1 configuration and installed invocation automatically select the role.
    if resolved==DEST_BIN or DEST_CONFIG.exists(): inferred.append('server')
    if resolved==SOURCE_BIN or SOURCE_CONFIG.exists(): inferred.append('client')
    if len(set(inferred))>1: raise RuntimeError('Both source and destination installations detected. Resolve the conflicting legacy installation before continuing.')
    if explicit and inferred and explicit!=inferred[0]: raise RuntimeError('Cannot switch an installed role. Complete uninstall first.')
    role=explicit or (inferred[0] if inferred else None)
    if not role:
        if argv in (['--help'],['-h']):
            print('TopikoBackup '+VERSION+' | one installer for SOURCE and DESTINATION\nUsage: sudo bash topiko-backup.sh setup [--role source|destination]\nUse --role source --help or --role destination --help to list role commands.'); return 0
        if argv and argv[0]!='setup': raise RuntimeError('No saved role. Run setup first, or specify --role source/destination.')
        print('\nTopikoBackup '+VERSION+' | Select this machine\n  [1] SOURCE      - files to back up (sends archives)\n  [2] DESTINATION - backup storage (receives archives)\n  [0] Cancel')
        while True:
            opt=input('Role (1/2/0): ').strip()
            if opt=='0': return 0
            if opt in ('1','2'): role={'1':'client','2':'server'}[opt]; break
            print('Choose 1, 2 or 0.')
    if argv!=['daemon']:
        # Shared for normal operations, exclusive on uninstall. Separate from removable app directories.
        LIFECYCLE_FD=os.open('/run/lock/topiko-backup-lifecycle.lock',os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
        st=os.fstat(LIFECYCLE_FD)
        if st.st_uid!=0 or not stat.S_ISREG(st.st_mode) or st.st_mode&0o077: raise RuntimeError('Unsafe lifecycle lock file.')
        try: fcntl.flock(LIFECYCLE_FD,fcntl.LOCK_SH|fcntl.LOCK_NB)
        except BlockingIOError: raise RuntimeError('TopikoBackup uninstall is in progress.') from None
        if resolved in (SOURCE_BIN,DEST_BIN) and not resolved.exists(): raise RuntimeError('TopikoBackup has been uninstalled.')
    # For upgraded 1.0.1 installations, save the detected role and expose the common command on first use.
    if resolved in (SOURCE_BIN,DEST_BIN) and argv!=['daemon']:
        if not ROLE_FILE.exists():
            fd,tmp=tempfile.mkstemp(prefix='.topiko-role-',dir=str(ROLE_FILE.parent))
            with os.fdopen(fd,'w') as f: f.write(role+'\n'); f.flush(); os.fsync(f.fileno())
            os.replace(tmp,ROLE_FILE)
        if role=='server' and not SOURCE_BIN.exists() and not SOURCE_BIN.is_symlink(): SOURCE_BIN.symlink_to(DEST_BIN)
    return role

SOURCE_RUNTIME=r"""
import urllib.error
import os, sys, re, json, time, stat, shutil, pathlib, tempfile, subprocess, hashlib, fcntl, contextlib, datetime, socket, argparse, threading, uuid, base64, ipaddress, urllib.request, urllib.parse, getpass, tarfile, signal, shlex, struct
from pathlib import Path
VERSION='1.2.0'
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

# Human-readable, terminal-only colors. Never color machine-readable stdout or the SSH protocol.
import builtins

def print(*args, **kw):
    stream=kw.get('file') or sys.stdout
    first=str(args[0]) if args else ''
    color=''
    if args and getattr(stream,'isatty',lambda:False)() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb':
        u=first.upper()
        if u.startswith(('ERROR:', 'INVALID:', 'FAILED:', 'CONNECTION TEST FAILED', 'TOPIKOBACKUP FAILED')): color='31;1'
        elif u.startswith(('OK:', 'SUCCESS:', 'TOPIKOBACKUP SUCCESS', 'REGISTERED:', 'CONFIGURATION SAVED', 'EXPORTED AND VERIFIED', 'ALL STORED CHECKSUMS VERIFIED')): color='32;1'
        elif u.startswith(('WARNING:', 'UPDATE AVAILABLE:', 'A VALUE IS REQUIRED', 'UNINSTALL WARNING')): color='33;1'
        elif u.startswith(('[1/3', '[2/3', '[3/3', '[INFO]', 'INFO:')): color='36;1'
    if color:
        sep=kw.pop('sep',' '); builtins.print('\033['+color+'m'+sep.join(map(str,args))+'\033[0m',**kw)
    else: builtins.print(*args,**kw)

def status_label(value):
    s=str(value); low=s.lower()
    if not sys.stdout.isatty() or 'NO_COLOR' in os.environ or os.getenv('TERM')=='dumb': return s
    c='32;1' if low in ('success','success (stored archive)','active','enabled') else '31;1' if low in ('failed','inactive','error') else '33;1' if low in ('disabled','running','never run','activating') else '0'
    return '\033['+c+'m'+s+'\033[0m'


def human_size(value):
    if value is None: return 'unknown'
    n=float(value)
    for unit in ('B','KiB','MiB','GiB','TiB','PiB'):
        if n<1024 or unit=='PiB':
            return (str(int(n)) if unit=='B' else ('%.2f'%n).rstrip('0').rstrip('.'))+' '+unit
        n/=1024

def local_time(value=None):
    # UTC timestamps stay unchanged in persisted state and protocol; only display/logs use server timezone.
    try:
        if value is None: dt=datetime.datetime.now(datetime.timezone.utc)
        elif isinstance(value,(int,float)): dt=datetime.datetime.fromtimestamp(value,datetime.timezone.utc)
        else: dt=datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
        if dt.tzinfo is None: dt=dt.replace(tzinfo=datetime.timezone.utc)
        return dt.astimezone().isoformat(sep=' ',timespec='seconds')
    except (ValueError,TypeError,OverflowError,OSError): return '-'

def display_time(value): return local_time(value) if value is not None and value!='-' and value!='' else '-'

def color_text(value,code):
    return '\033['+code+'m'+value+'\033[0m' if sys.stdout.isatty() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb' else value

def info_box(title,lines):
    # Public key is emitted on its own unmodified line (no padding/border characters in copied value).
    print('\n'+color_text('┌─ '+title,'32;1'))
    for line in lines: print(color_text(str(line),'36;1'))
    print(color_text('└─'+'─'*50,'32;1')+'\n')

def detail_box(title,fields):
    print('\n'+color_text('┌─ '+title,'32;1'))
    for label,value in fields: print('│ '+label+': '+str(value))
    print(color_text('└─'+'─'*50,'32;1'))

def telegram_message(title,icon,label,fields):
    # Plain text, no markup or token exposure; Telegram supports Unicode emoji.
    return icon+' TopikoBackup | '+title+'\n\n🖥 '+('Source' if ROLE=='server' else 'Profile')+': '+label+'\n'+'\n'.join(k+': '+str(v) for k,v in fields)+'\n🕒 Time: '+local_time()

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
            with os.fdopen(fd,'a') as f: f.write(local_time().replace(' ','T',1)+' '+msg+'\n')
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
    color='\033[38;2;17;206;152m' if sys.stdout.isatty() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb' else ''; end='\033[0m' if color else ''
    print('\n'+color+'='*64+'\n  TopikoBackup '+VERSION+' | '+title+'\n'+'='*64+end)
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
def telegram_api(token,method,fields=None):
    # Never include token, raw URLs, or raw exception objects in UI/logs.
    if not re.fullmatch(r'\d+:[A-Za-z0-9_-]+',str(token)): raise Error('Invalid bot token format. Obtain it from @BotFather.')
    if method not in ('getMe','sendMessage'): raise Error('Unsupported Telegram operation.')
    data=urllib.parse.urlencode(fields or {}).encode()
    try:
        with urllib.request.urlopen('https://api.telegram.org/bot'+token+'/'+method,data=data,timeout=12) as r:
            reply=json.load(r)
    except urllib.error.HTTPError as e:
        hints={400:'Invalid chat ID, or bot has not been started/added to the chat.',401:'Invalid or revoked bot token.',403:'Bot is blocked or lacks permission to send to this chat.',429:'Telegram rate limit; try again later.'}
        raise Error('Telegram HTTP '+str(e.code)+': '+hints.get(e.code,'API rejected the request.')) from None
    except Exception:
        raise Error('Cannot reach Telegram API (network, DNS, TLS or timeout).') from None
    if not isinstance(reply,dict) or not reply.get('ok'): raise Error('Telegram API rejected the request.')
    return reply.get('result',{})

def telegram_test(cfg,label=''):
    if not cfg or not cfg.get('token'): raise Error('Telegram is not configured. Enable it in Advanced settings first.')
    bot=telegram_api(cfg['token'],'getMe'); user=bot.get('username','') if isinstance(bot,dict) else ''
    if not re.fullmatch(r'[A-Za-z0-9_]{5,32}',user): raise Error('Telegram did not return a valid bot username.')
    print('OK: Bot token belongs to @'+user)
    print('Open https://t.me/'+user+' in Telegram and press Start (or send /start).')
    print('For a group/channel, add the bot and allow it to send messages.')
    print('Target chat ID:',cfg['chat'])
    if not yn('I started the bot / granted chat access; send a test message now',True): return False
    telegram_api(cfg['token'],'sendMessage',{'chat_id':cfg['chat'],'text':telegram_message('Test notification','✅',label or ('SOURCE' if ROLE=='client' else 'DESTINATION'),[('Status','Telegram delivery test'),('Version',VERSION)])})
    print('OK: Telegram accepted the test message. Check the target chat.'); return True

def notify(cfg,msg):
    if not cfg or not cfg.get('token'): return
    try: telegram_api(cfg['token'],'sendMessage',{'chat_id':cfg['chat'],'text':msg[:3900]})
    except Exception: log('Telegram notification failed (details suppressed).')

def telegram_prompt(old=None, candidates=(), destination=False):
    old=old or {}
    if not yn('Telegram notifications (optional)',bool(old.get('token'))): return {}
    reused=False
    if not old.get('token'):
        for name, cfg in candidates:
            if not cfg.get('token'): continue
            try:
                bot=telegram_api(cfg['token'],'getMe'); user=bot.get('username','')
                if not re.fullmatch(r'[A-Za-z0-9_]{5,32}',user): user='unknown'
            except Exception: user='unverified (network or token issue)'
            print('Existing Telegram settings on THIS machine: '+name+' | Bot: @'+user+' | Chat ID: '+cfg['chat']+' | Token: [hidden]')
            if yn('Reuse these credentials',False):
                old=dict(cfg,success=False); reused=True; break
    if reused: token=old['token']; chat=old['chat']
    else:
        token=ask('Bot token'+(' (Enter to keep current)' if old.get('token') else ''),secret=True,blank=bool(old.get('token')))
        token=token or old['token']; chat=ask('Chat ID',old.get('chat'))
    cfg=validate_telegram({'token':token,'chat':chat,'success':yn('Notify successful receipt as well (may duplicate SOURCE messages)' if destination else 'Notify successful backups',old.get('success',False))})
    while True:
        try:
            if telegram_test(cfg): break
            print('WARNING: Telegram test skipped; delivery is not verified.'); break
        except Error as e:
            print('ERROR:',e)
            if not yn('Retry the Telegram test (N = keep settings unverified)',False): break
    return cfg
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
    run(['systemctl','enable','--now',service]); remember_role(); ensure_alias()
REPO='taiko-ir/topiko-backup'
RELEASE_ASSET='topiko-backup.sh'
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

PINNED_RELEASE_FINGERPRINT='SHA256:eGdqiErp6FSxPlctrr681xIwoqR8kfJ7BAiYw75GK4o'
def release_key(tag=None):
    trust=BASE/'release-signing.pub'
    if trust.exists(): return public_key(trust.read_text())
    # Fixed independent fingerprint from the maintainer, not a key trusted solely by its download URL.
    urls=['https://github.com/'+REPO+'/releases/download/'+v+'/topiko-release.pub' for v in dict.fromkeys([tag or 'v1.0.1','v1.0.1'])]
    key=None
    for url in urls:
        try: key=public_key(fetch_release(url,4096).decode('ascii')); break
        except Exception: continue
    if key is None: raise Error('Cannot obtain pinned Topiko release key. Retry later, or enroll the independently verified public key manually.')
    if fingerprint(key)!=PINNED_RELEASE_FINGERPRINT: raise Error('Downloaded release signing key fingerprint mismatch. Update refused.')
    atomic(trust,key+'\n'); print('OK: Topiko release signing key verified and enrolled automatically.'); return key

def signed_digest(manifest,sig,asset,tag=None):
    key=release_key(tag)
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
    digest=signed_digest(manifest,sig,RELEASE_ASSET,tag); data=fetch_release(url+RELEASE_ASSET,4*MIB)
    if hashlib.sha256(data).hexdigest()!=digest or version_tuple(script_version(data))!=version_tuple(tag): raise Error('Release digest or version mismatch.')
    with tempfile.TemporaryDirectory() as td:
        p=Path(td)/RELEASE_ASSET; p.write_bytes(data); apply_update(p,digest)

def validate_executable(data):
    script_version(data)
    # Compile embedded Python without executing downloaded code.
    try:
        import ast
        py=data.split(b"<<'__TOPIKO_PY__'\n",1)[1].split(b'\n__TOPIKO_PY__\n',1)[0]; tree=ast.parse(py); compile(tree,'release','exec')
        if b'# TOPIKO_ROLE=client\n' in data[:200] and b'# TOPIKO_ROLE=server\n' in data[:200]:
            for name in ('SOURCE_RUNTIME','DESTINATION_RUNTIME'):
                vals=[node.value for node in tree.body if isinstance(node,ast.Assign) and any(isinstance(t,ast.Name) and t.id==name for t in node.targets)]
                if len(vals)!=1: raise Error('Unified release missing '+name)
                compile(ast.literal_eval(vals[0]),name,'exec')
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
    print('OK: Updated executable. Configuration retained. Previous executable:',str(BIN)+'.previous')

def rollback_local():
    previous=Path(str(BIN)+'.previous')
    if not previous.exists(): raise Error('No previous executable available.')
    data=previous.read_bytes(); validate_executable(data)
    print('Rollback to',script_version(data))
    if not yn('Restore previous executable',False): return False
    if version_tuple(script_version(data))<(1,1,0): stop_heartbeat()
    atomic(BIN,data,0o755); print('OK: Previous executable restored; configuration retained.'); return True

def update_menu():
    print('1 Check GitHub and install signed update\n2 Install local file with trusted SHA256\n3 Manually enroll release key (advanced recovery)\n4 Roll back previous version\n0 Back')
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
    if LOG.exists():
        out=run(['tail','-n','80',LOG],stdout=subprocess.PIPE,text=True).stdout
        for line in out.splitlines():
            first,sep,rest=line.partition(' ')
            if 'T' in first and re.match(r'^\d{4}-\d{2}-\d{2}T',first):
                shown=display_time(first)
                if shown!='-': line=shown+sep+rest
            print(line)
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
    header('SSH HOST FINGERPRINT | switch to DESTINATION terminal')
    print('ON DESTINATION (the machine storing backups), run:')
    info_box('ON DESTINATION — show the host fingerprint',['sudo topiko-backup fingerprint'])
    print('If not installed there, run:')
    info_box('ON DESTINATION — OpenSSH fallback',['ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'])
    print('COPY ONLY the SHA256:... value (not the whole ssh-keygen line).')
    print('RETURN TO THIS SOURCE terminal and paste that value below.')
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
        c['telegram']=telegram_prompt(c['telegram'],[(x,get_profile(x)['telegram']) for x in names() if x!=name]); c['verify_archive']=yn('Verify archive before sending',c['verify_archive'])
        c['cron']=ask('Five-field cron expression (calendar schedule, not elapsed interval)',c['cron'] or '0 * * * *',cron_expr) if yn('Use custom cron schedule',bool(c['cron'])) else ''
    else:
        c['telegram']=telegram_prompt(c['telegram'],[(x,get_profile(x)['telegram']) for x in names() if x!=name])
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
HB_UNIT='topiko-backup-heartbeat.service'
HB_TIMER='topiko-backup-heartbeat.timer'
HB_DIR=Path('/etc/systemd/system')
HB_SERVICE_TEXT='''[Unit]
Description=TopikoBackup source status heartbeat (no incoming connections)
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/topiko-backup heartbeat
TimeoutStartSec=900
UMask=0077
'''
HB_TIMER_TEXT='''[Unit]
Description=TopikoBackup independent source heartbeat
[Timer]
OnBootSec=45s
OnUnitInactiveSec=5min
AccuracySec=15s
[Install]
WantedBy=timers.target
'''
def heartbeat_timer(kick=False):
    # Independent of the backup cron. Only root-owned fixed unit files are installed.
    with lock(STATE/'heartbeat-install.lock'):
        changed=False
        for name,text in ((HB_UNIT,HB_SERVICE_TEXT),(HB_TIMER,HB_TIMER_TEXT)):
            p=HB_DIR/name
            if p.is_symlink() or (p.exists() and (p.stat().st_uid!=0 or not p.is_file())): raise Error('Unsafe heartbeat unit path: '+str(p))
            if not p.exists() or p.read_text()!=text:
                if p.exists(): raise Error('Unexpected heartbeat unit contents: '+str(p))
                atomic(p,text,0o644); changed=True
        if changed: run(['systemctl','daemon-reload'])
        if changed or subprocess.run(['systemctl','is-active','--quiet',HB_TIMER]).returncode:
            run(['systemctl','enable','--now',HB_TIMER])
        if kick: run(['systemctl','start','--no-block',HB_UNIT])

def stop_heartbeat():
    for name,text in ((HB_UNIT,HB_SERVICE_TEXT),(HB_TIMER,HB_TIMER_TEXT)):
        p=HB_DIR/name
        if p.is_symlink() or (p.exists() and (not p.is_file() or p.read_text()!=text)): raise Error('Unexpected heartbeat unit; review manually: '+str(p))
    if (HB_DIR/HB_TIMER).exists(): run(['systemctl','disable','--now',HB_TIMER])
    if (HB_DIR/HB_UNIT).exists(): run(['systemctl','stop',HB_UNIT])
    for name in (HB_TIMER,HB_UNIT): (HB_DIR/name).unlink(missing_ok=True)
    run(['systemctl','daemon-reload'])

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
    try: heartbeat_timer(kick=True)
    except Exception as e: print('WARNING: Configuration saved, but heartbeat timer setup failed:',e); log('Heartbeat timer setup failed: '+str(e))

def ssh_cmd(n,d,c):
    kh=pin_destination(n,d)
    return ['ssh','-F','/dev/null','-T','-p',str(d['port']),'-l',d['user'],'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','IdentityAgent=none','-o','IdentityFile='+str(key_path(n)),'-o','StrictHostKeyChecking=yes','-o','UserKnownHostsFile='+str(kh),'-o','GlobalKnownHostsFile=/dev/null','-o','HostKeyAlgorithms=ssh-ed25519','-o','ClearAllForwardings=yes','-o','ForwardAgent=no','-o','PasswordAuthentication=no','-o','KbdInteractiveAuthentication=no','-o','ConnectTimeout='+str(c['ssh_timeout']),'-o','ServerAliveInterval=15','-o','ServerAliveCountMax=3','--',d['host'],PROTOCOL]
def exchange(c,d,meta=None,payload=None,report=None,stats=False):
    cmd=ssh_cmd(c['name'],d,c)
    with tempfile.TemporaryFile() as err:
        p=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=err,start_new_session=True)
        timer=threading.Timer(c['job_timeout'] if meta else (8 if stats else (25 if report is not None else 60)),p.kill); timer.daemon=True; timer.start()
        try:
            send_line(p.stdin,meta or dict({'op':'ping','version':1},**({'monitor':report} if report is not None else {'stats':True} if stats else {}))); reply=json_line(p.stdout)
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
def cron_values(field,lo,hi):
    values=set()
    for part in field.split(','):
        base,_,step=part.partition('/'); step=int(step or '1')
        if base=='*': a,b=lo,hi
        elif '-' in base: a,b=map(int,base.split('-'))
        else: a=b=int(base)
        values.update(range(a,b+1,step))
    return values

def next_cron(expr,at):
    # Numeric Vixie cron, local timezone. DST handling remains approximate (cron daemon is authoritative).
    fields=cron_expr(expr).split(); minute,hour,dom,month,dow=[cron_values(f,*r) for f,r in zip(fields,[(0,59),(0,23),(1,31),(1,12),(0,7)])]
    if 7 in dow: dow.add(0)
    today=datetime.datetime.fromtimestamp(at).date()
    for offset in range(366*8):
        day=today+datetime.timedelta(days=offset)
        if day.month not in month: continue
        dm=day.day in dom; dw=(day.weekday()+1)%7 in dow
        if not ((dm and dw) if fields[2].startswith('*') or fields[4].startswith('*') else (dm or dw)): continue
        times=[]
        for h in sorted(hour):
            for m in sorted(minute):
                for dstflag in (-1,0,1):
                    try: t=time.mktime((day.year,day.month,day.day,h,m,0,-1,-1,dstflag))
                    except (OverflowError,ValueError,OSError): continue
                    if t>at and time.localtime(t)[:5]==(day.year,day.month,day.day,h,m): times.append(t)
        if times: return min(times)
    return None

def monitor_report(c):
    p=state_dir(c['name'])/'state.json'; st=load(p) if p.exists() else {}; t=time.time()
    if c['cron']:
        due=next_cron(c['cron'],t); delay=None if due is None else max(0,int(due-t))
    else: delay=max(0,min(c['interval']*60,int(st.get('last_attempt',0)+c['interval']*60-t)))
    svc='cron' if exists('apt-get') else 'crond'
    cron_ok=subprocess.run(['systemctl','is-active','--quiet',svc],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0
    # Report only simple diagnostic state, never paths, keys or tokens.
    return {'interval':c['interval'],'cron':c['cron'],'enabled':c['enabled'],'next_in':delay,'cron_ok':cron_ok,'state':st.get('status') if st.get('status') in ('running','success','failed','idle') else 'unknown','release':VERSION}

def send_heartbeat(c,d,report):
    r=exchange(c,d,report=report)
    if r.get('monitor')=='rate-limited':
        return 'recent'
    return r.get('monitor')=='ok'

def heartbeat(profile=None):
    import concurrent.futures
    jobs=[]; failures=0
    for n in ([profile] if profile else names()):
        try:
            c=get_profile(n); report=monitor_report(c)
            jobs.extend((c,d,report) for d in c['destinations'])
        except Exception as e: log(n+' heartbeat preparation failed: '+str(e)); failures+=1
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        futures={pool.submit(send_heartbeat,c,d,r):(c['name'],d['host']) for c,d,r in jobs}
        for f in concurrent.futures.as_completed(futures):
            n,h=futures[f]
            try:
                result=f.result()
                if result=='recent': print('INFO: Recent heartbeat already received; next timer will refresh | '+n+' -> '+h)
                elif result: print('OK: Heartbeat / schedule synced | '+n+' -> '+h)
                else: print('WARNING: Legacy destination does not acknowledge monitoring | '+n+' -> '+h)
            except Exception as e:
                failures+=1; log(n+' heartbeat to '+h+' failed: '+str(e)); print('WARNING: Heartbeat failed | '+n+' -> '+h+' | '+str(e))
    return failures

def test(c):
    for d in c['destinations']:
        r=exchange(c,d); print('OK:',d['user']+'@'+d['host'],r.get('source',''))
        try:
            result=send_heartbeat(c,d,monitor_report(c))
            if result=='recent': print('INFO: Recent heartbeat already received; next timer will refresh the schedule.')
            elif result: print('OK: Schedule synchronized with DESTINATION.')
            else: print('WARNING: Destination is older; backup works, monitoring is not synchronized.')
        except Exception as e: print('WARNING: Backup connection works, but monitoring sync failed:',e)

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
    excluded=set(c['excludes']+['/proc','/sys','/dev','/run',str(STATE),str(BASE),str(c['temp_dir']),str(LOG),'/var/lib/topiko-backup-preserved','/etc/topiko-backup.role'])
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
        st=load(sd/'state.json') if (sd/'state.json').exists() else {}
        if st.get('status') in ('success','failed'): st.setdefault('last_backup_result',st['status'])
        st['last_attempt']=time.time(); st['status']='running'; save(sd/'state.json',st)
        try:
            check_tools(c); purge_local(c); pending=sorted((p for p in pending_dir(c).iterdir() if p.is_dir() and JOB_RE.fullmatch(p.name) and (p/'job.json').is_file()),key=lambda p:p.stat().st_mtime)
            if pending:
                for p in pending: m=deliver(c,p)
            elif retry_only:
                print('No pending backups.'); st['status']='idle'; save(sd/'state.json',st); return
            else:
                print('[INFO] Creating and verifying '+c['compression']+' backup for '+n+' ...'); job=make_job(c)
                print('[INFO] Uploading archive over restricted SSH ...'); m=deliver(c,job)
            st.update(status='success',last_backup_result='success',last_success=now(),last_result_at=now(),size=m['size'],sha256=m['sha256']); st.pop('error',None); save(sd/'state.json',st)
            msg='TopikoBackup SUCCESS | '+n+' | '+str(m['size'])+' bytes | SHA256 verified'; print(msg); log(msg)
            if c['telegram'].get('success'): notify(c['telegram'],telegram_message('Backup successful','✅',n,[('📦 Size',human_size(m['size'])),('Integrity','SHA256 verified'),('Status','Uploaded')]))
        except Exception as e:
            st.update(status='failed',last_backup_result='failed',last_result_at=now(),error=str(e)[:1000]); save(sd/'state.json',st); msg='TopikoBackup FAILED | '+n+' | '+str(e); print(msg); log(msg); notify(c['telegram'],telegram_message('Backup failed','❌',n,[('Reason',str(e)),('Status','Requires attention')])); raise

def setup(args,edit=False):
    if not edit: install_base(args.skip_packages)
    private_dir(PROFILES); header('SOURCE SETUP | machine whose data is backed up'); advanced=menu_mode(); n=ask('Backup/profile name',getattr(args,'profile',None) or default_id(),ident)
    old=get_profile(n) if n in names() else None
    if old and not yn('Edit existing profile',True): return
    header('STEP 1 | SOURCE authentication public key')
    info_box('SOURCE PUBLIC SSH KEY — copy the entire line',[ensure_key(n)])
    print('To display it again ON SOURCE, run in another terminal:')
    info_box('ON SOURCE — show the public key',['sudo topiko-backup key --profile '+n])
    header('STEP 2 | switch to DESTINATION terminal')
    print('ON DESTINATION, run:')
    info_box('ON DESTINATION — register this SOURCE',['sudo topiko-backup register'])
    print('If not installed: sudo bash topiko-backup.sh setup --role destination')
    print('Source name: '+n+' | Suggested SSH user: '+default_user(n))
    print('Paste the entire ssh-ed25519 public key when asked. Never copy a private key.')
    header('STEP 3 | return to THIS SOURCE terminal')
    print('Continue below. The destination host fingerprint is a DIFFERENT value. Keep both terminals open.')
    c=prompt_config(n,advanced,old)
    if c['age_recipient'] and not exists('age') and yn('Install age using package manager',True): packages(['age'])
    # Do not publish a new schedule before registration is confirmed and the restricted receiver replies.
    check_tools(c); secure_path(c['temp_dir']); state_dir(n)
    header('STEP 4 | confirm registration and test connection')
    while True:
        print('Before continuing, register the entire SOURCE public key on EACH destination.')
        info_box('SOURCE PUBLIC SSH KEY',[ensure_key(n)])
        info_box('ON EACH DESTINATION',['sudo topiko-backup register'])
        for d in c['destinations']: print('Destination:',d['host'],'| SSH user:',d['user'],'| Source name:',n)
        if not yn('Have you registered the SOURCE key on every destination',False):
            if yn('Return to the destination terminal, finish registration, then retry',True): continue
            print('WARNING: Setup cancelled. No new schedule saved; the generated public key is retained.'); return
        try:
            # Plain ping only: no schedule/heartbeat for uncommitted settings.
            for d in c['destinations']:
                r=exchange(c,d)
                if r.get('source')!=n or r.get('version')!=1: raise Error('Destination identity mismatch for '+d['host']+'; register the matching profile name.')
                print('OK: Restricted SSH receiver verified | '+d['user']+'@'+d['host'])
            break
        except Exception as e:
            print('Connection test failed:',e)
            print('WARNING: No first backup will run until SSH authentication and the receiver work.')
            print('Check the destination SSH username, public key, source name, allowed IP and receiver status.')
            info_box('ON DESTINATION — check registration',['sudo topiko-backup status'])
            if not yn('Retry the connection after correcting the destination',True):
                print('WARNING: Setup cancelled. No new schedule saved; the generated public key is retained.'); return
    install_config(c); print('Configuration saved. Automatic schedule installed.')
    if yn('Run first backup now',True): execute(n)
def select_profile(value=None):
    ns=names()
    if value: return ident(value)
    if len(ns)==1: return ns[0]
    if not ns: raise Error('No profiles. Run setup first.')
    print('Profiles:',', '.join(ns)); return ask('Profile',ns[0],lambda v:choice(v,ns))
def remote_stats(c,d):
    try:
        r=exchange(c,d,stats=True)
        q=r.get('stats')
        if r.get('source')!=c['name'] or r.get('version')!=1 or not isinstance(q,dict) or set(q)!={'count','bytes','last'}: raise Error('Statistics unsupported')
        if type(q['count']) is not int or not 0<=q['count']<=10**12 or type(q['bytes']) is not int or not 0<=q['bytes']<=10**20: raise Error('Invalid statistics')
        if q['last'] is not None and (type(q['last']) is not int or not 0<=q['last']<=253402300799): raise Error('Invalid archive time')
        return q
    except Exception: return None

def profile_overview():
    import concurrent.futures
    rows=[]
    for n in names():
        c=get_profile(n); p=state_dir(n)/'state.json'; st=load(p) if p.exists() else {}
        rows.append((n,c,st,[]))
    # Only authenticated aggregate metadata for the matching registered source. No archive paths or contents.
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        jobs={pool.submit(remote_stats,c,d):(rs,d) for _,c,_,rs in rows for d in c['destinations']}
        for f in concurrent.futures.as_completed(jobs):
            rs,d=jobs[f]; rs.append((d,f.result()))
    return rows

def status(detailed=True):
    print('\n'+color_text('BACKUP OVERVIEW — remote stored copies | server local time','36;1'))
    for n,c,st,rs in profile_overview():
        known=[q for _,q in rs if q is not None]; complete=len(known)==len(rs) and bool(rs)
        count=sum(q['count'] for q in known); size=sum(q['bytes'] for q in known)
        last=max((q['last'] for q in known if q['last'] is not None),default=None)
        count_text=str(count) if complete else str(count)+'+ (partial)' if known else 'unknown'
        size_text=human_size(size) if complete else human_size(size)+'+ (partial)' if known else 'unknown'
        last_text=display_time(last) if complete else display_time(last)+' (partial)' if known else 'unknown'
        enabled=status_label('Enabled' if c['enabled'] else 'Disabled'); result=status_label(st.get('last_backup_result') or st.get('status','never run'))
        if not detailed:
            print(n,'|',enabled,'|',count_text,'backups |',size_text,'| Last:',last_text,'|',result)
            continue
        detail_box(n,[('Status',enabled),('Schedule',c['cron'] or str(c['interval'])+' min'),('Stored copies',count_text),('Stored size',size_text),('Latest stored archive',last_text),('Last completed backup result',result),('Current run state',status_label(st.get('status','never run'))),('Last result time',display_time(st.get('last_result_at') or st.get('last_attempt'))),('Last successful source run',display_time(st.get('last_success'))),('Last successful size',human_size(st.get('size'))),('Last error',st.get('error','-') if (st.get('last_backup_result') or st.get('status'))=='failed' else '-')])
        for d,q in sorted(rs,key=lambda item:(item[0]['host'],item[0]['port'],item[0]['user'])):
            print('  '+d['host']+':'+str(d['port'])+' | '+(str(q['count'])+' backups | '+human_size(q['bytes'])+' | Last: '+display_time(q['last']) if q is not None else 'Statistics unavailable (connection or older destination)'))
    print('')
def edit_fields(n,field):
    c=get_profile(n)
    if field=='paths': c['paths']=paths_input('Backup paths',c['paths'],not c['databases'])
    elif field=='schedule':
        c['interval']=num('Backup interval in minutes',c['interval'],1,525600); c['cron']=ask('Cron expression',c['cron'] or '0 * * * *',cron_expr) if yn('Custom cron',bool(c['cron'])) else ''
    elif field=='dest':
        info_box('SOURCE PUBLIC SSH KEY',[ensure_key(n)]); c['destinations'][0]=dest_prompt(n,c['destinations'][0])
    else: c=prompt_config(n,True,c)
    install_config(config_validate(c))
def repair():
    install_base(False); private_dir(PROFILES)
    for n in names():
        c=get_profile(n); check_tools(c);
        if not key_path(n).exists(): raise Error('Private key missing for '+n+'; generate a new key and re-register it on the destination.')
        ensure_key(n); secure_path(c['temp_dir']); state_dir(n)
        for d in c['destinations']: pin_destination(n,d)
    cron_write(); heartbeat_timer(kick=True); print('Local installation repaired. Run test to validate each remote endpoint.')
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
def uninstall_confirm():
    header('COMPLETE UNINSTALL | backup archives will be preserved')
    print('UNINSTALL WARNING: This removes configuration, profiles, credentials, SSH pins, schedules, logs and installed executables for this role.')
    print('Existing backup archives are retained separately; new installation requires setup and fresh SSH registration.')
    print('To pause without losing settings, choose Enable/Disable in the main menu instead.')
    return ask('Type UNINSTALL exactly to confirm (or CANCEL)', 'CANCEL',lambda v:choice(v,['UNINSTALL','CANCEL']))=='UNINSTALL'

def remove_private_tree(p):
    if not p.exists() and not p.is_symlink(): return
    s=p.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o077: raise Error('Unsafe application directory; refusing removal: '+str(p))
    shutil.rmtree(p)

def remove_common():
    CRON.unlink(missing_ok=True)
    for p in (LOG,*[Path(str(LOG)+'.'+str(i)+'.gz') for i in range(1,6)],Path(str(LOG)+'.1.gz.tmp')): p.unlink(missing_ok=True)
    remove_private_tree(BASE); remove_private_tree(STATE)
    Path(str(BIN)+'.previous').unlink(missing_ok=True)
    # Remove only the alias created by this release, not arbitrary binaries.
    alias=Path('/usr/local/sbin/topiko-backup')
    if ROLE=='server' and alias.is_symlink() and alias.resolve()==BIN: alias.unlink()
    BIN.unlink(missing_ok=True)
    ROLE_FILE.unlink(missing_ok=True)
    print('OK: TopikoBackup uninstalled. Fresh setup is required.')

PRESERVED_ROOT=Path('/var/lib/topiko-backup-preserved')
def uninstall():
    if not uninstall_confirm(): return False
    exclusive_lifecycle()
    # Stop future scheduled calls first. All active root operations must have released the lifecycle lock.
    CRON.unlink(missing_ok=True)
    preserved=None
    root=STATE/'profiles'
    if root.is_dir():
        for profile in root.iterdir():
            if not ID_RE.fullmatch(profile.name) or profile.is_symlink() or not profile.is_dir(): continue
            for kind in ('local','pending'):
                src=profile/kind
                if not src.is_dir() or src.is_symlink() or not any(src.iterdir()): continue
                if preserved is None:
                    preserved=private_dir(secure_path(PRESERVED_ROOT)/(stamp()+'-'+uuid.uuid4().hex[:8])); print('[INFO] Preserving archives in '+str(preserved))
                dest=private_dir(preserved/profile.name)/kind
                # Atomic move only; on a separate mount stop rather than deleting archives after an unverified copy.
                try: os.rename(src,dest)
                except OSError as e: raise Error('Cannot safely move local archives; preserve this directory manually before retry: '+str(src)) from e
    if preserved: print('OK: Local and pending archives preserved at '+str(preserved))
    else: print('[INFO] No retained local or pending archives found.')
    print('[INFO] Remote backup archives are not touched. Custom temporary directories outside managed state are not deleted.')
    stop_heartbeat(); remove_common(); return True

def menu():
    while True:
        header('SOURCE MANAGER | sends backups'); status(False); update_notice(); print(color_text('MANAGEMENT MENU','36;1')); print('1 Run backup now (manual)\n2 Edit files and directories to back up\n3 Edit automatic backup schedule\n4 Edit destination SSH settings\n5 Advanced profile settings\n6 Detailed backup status and logs\n7 Test destination SSH connection\n8 Add a new backup profile\n9 Enable / disable automatic backup for a profile\n10 Diagnose & repair installation\n11 Retry failed / pending uploads\n12 Restore archive to a separate directory\n13 Check updates / rollback\n14 Complete uninstall (preserve archives)\n15 Test Telegram notification\n16 Show SOURCE public SSH key\n17 Sync schedule / send heartbeat now\n18 Show command help\n19 Detailed backup status\n0 Exit')
        opt=ask('Select option','0')
        try:
            if opt=='0': return
            if opt in ('1','2','3','4','5','7','9','11'):
                n=select_profile()
                if opt=='1': execute(n)
                elif opt=='11': execute(n,retry_only=True)
                elif opt=='7': test(get_profile(n))
                elif opt=='9':
                    c=get_profile(n); c['enabled']=not c['enabled']; install_config(c,pin=False); print('OK: Automatic backups '+('enabled' if c['enabled'] else 'disabled')+' for '+n+'; settings preserved.')
                else: edit_fields(n,{'2':'paths','3':'schedule','4':'dest','5':'advanced'}[opt])
            elif opt=='6': status(); show_logs()
            elif opt=='8': setup(argparse.Namespace(skip_packages=True,profile=None),True)
            elif opt=='10': repair()
            elif opt=='12': restore(argparse.Namespace(archive=ask('Local archive'),target=ask('New absolute restore directory'),identity=ask('Age identity (optional)',blank=True),member=[]))
            elif opt=='13':
                if update_menu(): return
            elif opt=='14':
                if uninstall(): return
            elif opt=='15':
                n=select_profile(); telegram_test(get_profile(n)['telegram'],n)
            elif opt=='16': info_box('SOURCE PUBLIC SSH KEY — copy the entire line',[ensure_key(select_profile())])
            elif opt=='17': heartbeat(select_profile())
            elif opt=='18': run([str(BIN),'--help'])
            elif opt=='19': status()
            else: print('Invalid option.')
        except Exception as e: downgrade_lifecycle(); print('ERROR:',e); log('Menu: '+str(e))
def main():
    ap=argparse.ArgumentParser(prog='topiko-backup',description='TopikoBackup SOURCE manager (sends backups)'); ap.add_argument('--version',action='version',version=VERSION); sp=ap.add_subparsers(dest='cmd')
    s=sp.add_parser('setup',help='Install or configure this machine'); s.add_argument('--skip-packages',action='store_true'); s.add_argument('--profile')
    descriptions={'run':'Create and upload a backup now','retry':'Retry pending uploads','test':'Test destination SSH and sync schedule','config':'Edit advanced profile settings','enable':'Resume scheduled backup','disable':'Pause scheduled backup','key':'Print SOURCE authentication public key','export-config':'Export configuration without Telegram credentials','telegram-test':'Test Telegram delivery','heartbeat':'Send status / schedule to destination now'}
    for x in descriptions:
        p=sp.add_parser(x,help=descriptions[x]); p.add_argument('--profile')
        if x=='run': p.add_argument('--scheduled',action='store_true',help=argparse.SUPPRESS)
    p=sp.add_parser('configure',help='Noninteractive JSON profile install'); p.add_argument('file'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('update',help='Install a local file with independently trusted SHA256'); p.add_argument('file'); p.add_argument('sha256')
    p=sp.add_parser('check-updates',help='Check GitHub for newer release'); p.add_argument('--quiet',action='store_true')
    p=sp.add_parser('trust-release-key',help='Enroll release public key (advanced recovery)'); p.add_argument('file')
    sp.add_parser('update-github',help='Install signed GitHub release after confirmation'); sp.add_parser('rollback',help='Restore previous executable')
    p=sp.add_parser('restore',help='Restore local archive into a separate directory'); p.add_argument('archive'); p.add_argument('target'); p.add_argument('--identity'); p.add_argument('--member',action='append',default=[])
    for x,h in {'status':'Show detailed source and remote backup statistics','logs':'Show recent logs','repair':'Repair installation and start heartbeat timer','tick':'Internal Cron dispatcher','uninstall':'Remove program and configuration; preserve archives'}.items(): sp.add_parser(x,help=h)
    a=ap.parse_args(ARGS); require_root(); os.umask(0o077)
    if a.cmd is None:
        if not BIN.exists() or not names(): setup(argparse.Namespace(skip_packages=False,profile=None))
        else: menu()
    elif a.cmd=='setup': setup(a)
    elif a.cmd=='configure': install_base(a.skip_packages); private_dir(PROFILES); install_config(config_validate(load(a.file))); print('Public key:',ensure_key(load(a.file)['name']))
    elif a.cmd=='tick':
        try: heartbeat_timer()
        except Exception as e: log('Heartbeat timer setup failed: '+str(e))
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
    elif a.cmd=='heartbeat':
        if a.profile: select_profile(a.profile)
        try: heartbeat_timer()
        except Exception as e: print('WARNING: Cannot ensure periodic heartbeat timer:',e); log('Heartbeat timer setup failed: '+str(e))
        return 1 if heartbeat(a.profile) else 0
    elif a.cmd in ('run','retry','test','config','enable','disable','key','export-config','telegram-test'):
        n=select_profile(a.profile) if a.cmd!='key' or (not a.profile and names()) else ident(a.profile or default_id())
        if a.cmd=='key': print(ensure_key(n))
        elif a.cmd=='run': execute(n,scheduled=a.scheduled)
        elif a.cmd=='retry': execute(n,retry_only=True)
        elif a.cmd=='test': test(get_profile(n))
        elif a.cmd=='telegram-test': telegram_test(get_profile(n)['telegram'],n)
        elif a.cmd=='config': edit_fields(n,'advanced')
        elif a.cmd=='export-config':
            c=get_profile(n); c['telegram']={}; print(json.dumps(c,indent=2))
        else:
            c=get_profile(n); c['enabled']=a.cmd=='enable'; install_config(c,pin=False); print('OK: Automatic backups '+('enabled' if c['enabled'] else 'disabled')+' for '+n)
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

"""
DESTINATION_RUNTIME=r"""
import urllib.error
import os, sys, re, json, time, stat, shutil, pathlib, tempfile, subprocess, hashlib, fcntl, contextlib, datetime, socket, argparse, threading, uuid, base64, ipaddress, urllib.request, urllib.parse, getpass, tarfile, signal, shlex, struct
from pathlib import Path
VERSION='1.2.0'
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

# Human-readable, terminal-only colors. Never color machine-readable stdout or the SSH protocol.
import builtins

def print(*args, **kw):
    stream=kw.get('file') or sys.stdout
    first=str(args[0]) if args else ''
    color=''
    if args and getattr(stream,'isatty',lambda:False)() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb':
        u=first.upper()
        if u.startswith(('ERROR:', 'INVALID:', 'FAILED:', 'CONNECTION TEST FAILED', 'TOPIKOBACKUP FAILED')): color='31;1'
        elif u.startswith(('OK:', 'SUCCESS:', 'TOPIKOBACKUP SUCCESS', 'REGISTERED:', 'CONFIGURATION SAVED', 'EXPORTED AND VERIFIED', 'ALL STORED CHECKSUMS VERIFIED')): color='32;1'
        elif u.startswith(('WARNING:', 'UPDATE AVAILABLE:', 'A VALUE IS REQUIRED', 'UNINSTALL WARNING')): color='33;1'
        elif u.startswith(('[1/3', '[2/3', '[3/3', '[INFO]', 'INFO:')): color='36;1'
    if color:
        sep=kw.pop('sep',' '); builtins.print('\033['+color+'m'+sep.join(map(str,args))+'\033[0m',**kw)
    else: builtins.print(*args,**kw)

def status_label(value):
    s=str(value); low=s.lower()
    if not sys.stdout.isatty() or 'NO_COLOR' in os.environ or os.getenv('TERM')=='dumb': return s
    c='32;1' if low in ('success','success (stored archive)','active','enabled') else '31;1' if low in ('failed','inactive','error') else '33;1' if low in ('disabled','running','never run','activating') else '0'
    return '\033['+c+'m'+s+'\033[0m'


def human_size(value):
    if value is None: return 'unknown'
    n=float(value)
    for unit in ('B','KiB','MiB','GiB','TiB','PiB'):
        if n<1024 or unit=='PiB':
            return (str(int(n)) if unit=='B' else ('%.2f'%n).rstrip('0').rstrip('.'))+' '+unit
        n/=1024

def local_time(value=None):
    # UTC timestamps stay unchanged in persisted state and protocol; only display/logs use server timezone.
    try:
        if value is None: dt=datetime.datetime.now(datetime.timezone.utc)
        elif isinstance(value,(int,float)): dt=datetime.datetime.fromtimestamp(value,datetime.timezone.utc)
        else: dt=datetime.datetime.fromisoformat(value.replace('Z','+00:00'))
        if dt.tzinfo is None: dt=dt.replace(tzinfo=datetime.timezone.utc)
        return dt.astimezone().isoformat(sep=' ',timespec='seconds')
    except (ValueError,TypeError,OverflowError,OSError): return '-'

def display_time(value): return local_time(value) if value is not None and value!='-' and value!='' else '-'

def color_text(value,code):
    return '\033['+code+'m'+value+'\033[0m' if sys.stdout.isatty() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb' else value

def info_box(title,lines):
    # Public key is emitted on its own unmodified line (no padding/border characters in copied value).
    print('\n'+color_text('┌─ '+title,'32;1'))
    for line in lines: print(color_text(str(line),'36;1'))
    print(color_text('└─'+'─'*50,'32;1')+'\n')

def detail_box(title,fields):
    print('\n'+color_text('┌─ '+title,'32;1'))
    for label,value in fields: print('│ '+label+': '+str(value))
    print(color_text('└─'+'─'*50,'32;1'))

def telegram_message(title,icon,label,fields):
    # Plain text, no markup or token exposure; Telegram supports Unicode emoji.
    return icon+' TopikoBackup | '+title+'\n\n🖥 '+('Source' if ROLE=='server' else 'Profile')+': '+label+'\n'+'\n'.join(k+': '+str(v) for k,v in fields)+'\n🕒 Time: '+local_time()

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
            with os.fdopen(fd,'a') as f: f.write(local_time().replace(' ','T',1)+' '+msg+'\n')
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
    color='\033[38;2;17;206;152m' if sys.stdout.isatty() and 'NO_COLOR' not in os.environ and os.getenv('TERM')!='dumb' else ''; end='\033[0m' if color else ''
    print('\n'+color+'='*64+'\n  TopikoBackup '+VERSION+' | '+title+'\n'+'='*64+end)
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
def telegram_api(token,method,fields=None):
    # Never include token, raw URLs, or raw exception objects in UI/logs.
    if not re.fullmatch(r'\d+:[A-Za-z0-9_-]+',str(token)): raise Error('Invalid bot token format. Obtain it from @BotFather.')
    if method not in ('getMe','sendMessage'): raise Error('Unsupported Telegram operation.')
    data=urllib.parse.urlencode(fields or {}).encode()
    try:
        with urllib.request.urlopen('https://api.telegram.org/bot'+token+'/'+method,data=data,timeout=12) as r:
            reply=json.load(r)
    except urllib.error.HTTPError as e:
        hints={400:'Invalid chat ID, or bot has not been started/added to the chat.',401:'Invalid or revoked bot token.',403:'Bot is blocked or lacks permission to send to this chat.',429:'Telegram rate limit; try again later.'}
        raise Error('Telegram HTTP '+str(e.code)+': '+hints.get(e.code,'API rejected the request.')) from None
    except Exception:
        raise Error('Cannot reach Telegram API (network, DNS, TLS or timeout).') from None
    if not isinstance(reply,dict) or not reply.get('ok'): raise Error('Telegram API rejected the request.')
    return reply.get('result',{})

def telegram_test(cfg,label=''):
    if not cfg or not cfg.get('token'): raise Error('Telegram is not configured. Enable it in Advanced settings first.')
    bot=telegram_api(cfg['token'],'getMe'); user=bot.get('username','') if isinstance(bot,dict) else ''
    if not re.fullmatch(r'[A-Za-z0-9_]{5,32}',user): raise Error('Telegram did not return a valid bot username.')
    print('OK: Bot token belongs to @'+user)
    print('Open https://t.me/'+user+' in Telegram and press Start (or send /start).')
    print('For a group/channel, add the bot and allow it to send messages.')
    print('Target chat ID:',cfg['chat'])
    if not yn('I started the bot / granted chat access; send a test message now',True): return False
    telegram_api(cfg['token'],'sendMessage',{'chat_id':cfg['chat'],'text':telegram_message('Test notification','✅',label or ('SOURCE' if ROLE=='client' else 'DESTINATION'),[('Status','Telegram delivery test'),('Version',VERSION)])})
    print('OK: Telegram accepted the test message. Check the target chat.'); return True

def notify(cfg,msg):
    if not cfg or not cfg.get('token'): return True
    try: telegram_api(cfg['token'],'sendMessage',{'chat_id':cfg['chat'],'text':msg[:3900]}); return True
    except Exception: log('Telegram notification failed (details suppressed).'); return False

def telegram_prompt(old=None, candidates=(), destination=False):
    old=old or {}
    if not yn('Telegram notifications (optional)',bool(old.get('token'))): return {}
    reused=False
    if not old.get('token'):
        for name, cfg in candidates:
            if not cfg.get('token'): continue
            try:
                bot=telegram_api(cfg['token'],'getMe'); user=bot.get('username','')
                if not re.fullmatch(r'[A-Za-z0-9_]{5,32}',user): user='unknown'
            except Exception: user='unverified (network or token issue)'
            print('Existing Telegram settings on THIS machine: '+name+' | Bot: @'+user+' | Chat ID: '+cfg['chat']+' | Token: [hidden]')
            if yn('Reuse these credentials',False):
                old=dict(cfg,success=False); reused=True; break
    if reused: token=old['token']; chat=old['chat']
    else:
        token=ask('Bot token'+(' (Enter to keep current)' if old.get('token') else ''),secret=True,blank=bool(old.get('token')))
        token=token or old['token']; chat=ask('Chat ID',old.get('chat'))
    cfg=validate_telegram({'token':token,'chat':chat,'success':yn('Notify successful receipt as well (may duplicate SOURCE messages)' if destination else 'Notify successful backups',old.get('success',False))})
    while True:
        try:
            if telegram_test(cfg): break
            print('WARNING: Telegram test skipped; delivery is not verified.'); break
        except Error as e:
            print('ERROR:',e)
            if not yn('Retry the Telegram test (N = keep settings unverified)',False): break
    return cfg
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
    run(['systemctl','enable','--now',service]); remember_role(); ensure_alias()
REPO='taiko-ir/topiko-backup'
RELEASE_ASSET='topiko-backup.sh'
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

PINNED_RELEASE_FINGERPRINT='SHA256:eGdqiErp6FSxPlctrr681xIwoqR8kfJ7BAiYw75GK4o'
def release_key(tag=None):
    trust=BASE/'release-signing.pub'
    if trust.exists(): return public_key(trust.read_text())
    # Fixed independent fingerprint from the maintainer, not a key trusted solely by its download URL.
    urls=['https://github.com/'+REPO+'/releases/download/'+v+'/topiko-release.pub' for v in dict.fromkeys([tag or 'v1.0.1','v1.0.1'])]
    key=None
    for url in urls:
        try: key=public_key(fetch_release(url,4096).decode('ascii')); break
        except Exception: continue
    if key is None: raise Error('Cannot obtain pinned Topiko release key. Retry later, or enroll the independently verified public key manually.')
    if fingerprint(key)!=PINNED_RELEASE_FINGERPRINT: raise Error('Downloaded release signing key fingerprint mismatch. Update refused.')
    atomic(trust,key+'\n'); print('OK: Topiko release signing key verified and enrolled automatically.'); return key

def signed_digest(manifest,sig,asset,tag=None):
    key=release_key(tag)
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
    digest=signed_digest(manifest,sig,RELEASE_ASSET,tag); data=fetch_release(url+RELEASE_ASSET,4*MIB)
    if hashlib.sha256(data).hexdigest()!=digest or version_tuple(script_version(data))!=version_tuple(tag): raise Error('Release digest or version mismatch.')
    with tempfile.TemporaryDirectory() as td:
        p=Path(td)/RELEASE_ASSET; p.write_bytes(data); apply_update(p,digest)

def validate_executable(data):
    script_version(data)
    # Compile embedded Python without executing downloaded code.
    try:
        import ast
        py=data.split(b"<<'__TOPIKO_PY__'\n",1)[1].split(b'\n__TOPIKO_PY__\n',1)[0]; tree=ast.parse(py); compile(tree,'release','exec')
        if b'# TOPIKO_ROLE=client\n' in data[:200] and b'# TOPIKO_ROLE=server\n' in data[:200]:
            for name in ('SOURCE_RUNTIME','DESTINATION_RUNTIME'):
                vals=[node.value for node in tree.body if isinstance(node,ast.Assign) and any(isinstance(t,ast.Name) and t.id==name for t in node.targets)]
                if len(vals)!=1: raise Error('Unified release missing '+name)
                compile(ast.literal_eval(vals[0]),name,'exec')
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
    print('OK: Updated executable. Configuration retained. Previous executable:',str(BIN)+'.previous')

def rollback_local():
    previous=Path(str(BIN)+'.previous')
    if not previous.exists(): raise Error('No previous executable available.')
    data=previous.read_bytes(); validate_executable(data)
    print('Rollback to',script_version(data))
    if not yn('Restore previous executable',False): return False
    atomic(BIN,data,0o755); print('OK: Previous executable restored; configuration retained.'); return True

def update_menu():
    print('1 Check GitHub and install signed update\n2 Install local file with trusted SHA256\n3 Manually enroll release key (advanced recovery)\n4 Roll back previous version\n0 Back')
    opt=ask('Select option','0')
    if opt=='1': github_update(); return True
    elif opt=='2': apply_update(ask('Release script file'),ask('Trusted SHA256')); return True
    elif opt=='3': trust_release_key(ask('Release signing public key file'))
    elif opt=='4': rollback(); return True
    return False

def show_logs():
    if LOG.exists():
        out=run(['tail','-n','80',LOG],stdout=subprocess.PIPE,text=True).stdout
        for line in out.splitlines():
            first,sep,rest=line.partition(' ')
            if 'T' in first and re.match(r'^\d{4}-\d{2}-\d{2}T',first):
                shown=display_time(first)
                if shown!='-': line=shown+sep+rest
            print(line)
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
DEFAULT={'allowed_ip':'Any','policy':'both','max_count':100,'max_age_days':30,'protect_hours':24,'quota_bytes':0,'max_bytes':0,'min_free':10,'expected_minutes':60,'min_interval_seconds':300,'upload_timeout':7200,'incomplete_hours':24,'missing_alert':False,'grace_minutes':60,'heartbeat_timeout_minutes':20,'telegram':{}}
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
    for k,a,b in [('max_count',1,1000000),('max_age_days',1,36500),('protect_hours',1,87600),('quota_bytes',0,2**60),('max_bytes',0,2**60),('min_free',1,90),('expected_minutes',1,525600),('grace_minutes',1,10080),('heartbeat_timeout_minutes',10,1440),('min_interval_seconds',1,86400),('upload_timeout',60,86400),('incomplete_hours',1,720)]: c[k]=integer(c[k],a,b)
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
def host_fingerprint(boxed=False):
    # The standard ED25519 host key; custom HostKey paths can be checked manually.
    p=Path('/etc/ssh/ssh_host_ed25519_key.pub')
    if not p.exists(): raise Error('Default ED25519 host key not found; inspect sshd HostKey configuration.')
    value=fingerprint(p.read_text())
    if boxed: info_box('DESTINATION HOST FINGERPRINT — copy only SHA256:...',[value])
    else: print(value)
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
    atomic(UNITFILE,unit,0o644); run(['systemctl','daemon-reload']); run(['systemctl','enable','--now',UNIT]); run(['systemctl','restart',UNIT]); run(['systemctl','is-active','--quiet',UNIT]); cron_write()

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
    print('Registered:',n,'| SSH user:',c['user'],'| quota:',human_size(c['quota_bytes']),'| max file:',human_size(c['max_bytes']))
    print('DESTINATION host fingerprint: copy ONLY the SHA256:... line into SOURCE setup:'); host_fingerprint(True)
    print('Return to the open SOURCE setup and confirm registration; it will test the receiver before starting a backup.')
    info_box('ON SOURCE — manual test (after setup is saved)',['sudo topiko-backup test --profile '+n])
    log('Configured source '+n)

def source_prompt(advanced,old=None):
    old=old or {}; n=ask('Source name (same as source profile)',old.get('name'),ident); c=dict(DEFAULT,**old); c['name']=n
    c['user']=ask('SSH backup username',old.get('user',default_user(n)),username)
    header('STEP 1 | switch to SOURCE terminal (machine sending backups)')
    print('Run ON SOURCE:')
    info_box('ON SOURCE — display its public key',['sudo topiko-backup key --profile '+n])
    print('If not installed, run ON SOURCE and leave setup open when the key is displayed:')
    info_box('ON SOURCE — start setup',['sudo bash topiko-backup.sh setup --role source --profile '+n])
    print('Copy the ENTIRE public key line starting ssh-ed25519 (never a private key).')
    print('Example: ssh-ed25519 AAAAC3Nza... topiko-backup:'+n)
    header('STEP 2 | return to THIS DESTINATION terminal')
    print('Paste that SOURCE public key below. Do NOT paste a SHA256 fingerprint or release signing key.')
    c['public_key']=ask('Source ED25519 public key',old.get('public_key'),public_key)
    info_box('SOURCE PUBLIC SSH KEY — received',[c['public_key']])
    print('Retention never deletes the newest archive or archives within the protected window (default 24h).')
    if advanced:
        c['allowed_ip']=ask('Allowed source IP/CIDR (Any = no IP filter)',c['allowed_ip'],lambda v:'Any' if v=='Any' else str(ipaddress.ip_network(v,strict=False)))
        c['policy']=ask('Retention (count/days/both/none)',c['policy'],lambda v:choice(v,['count','days','both','none']))
        if c['policy'] in ('count','both'): c['max_count']=num('Maximum backup count',c['max_count'],1,1000000)
        if c['policy'] in ('days','both'): c['max_age_days']=num('Maximum age (days)',c['max_age_days'],1,36500)
        c['protect_hours']=num('Minimum protected age (hours; last backup always protected)',c['protect_hours'],1,87600)
        c['quota_bytes']=size_prompt('Storage quota (Auto or e.g. 50GiB)',c['quota_bytes']); c['max_bytes']=size_prompt('Maximum backup size (Auto or e.g. 10GiB)',c['max_bytes'])
        c['min_free']=num('Minimum free disk percent',c['min_free'],1,90)
        c['min_interval_seconds']=num('Minimum seconds between accepted new backups',c['min_interval_seconds'],1,86400)
        c['upload_timeout']=num('Maximum upload duration (seconds)',c['upload_timeout'],60,86400); c['incomplete_hours']=num('Incomplete file retention hours',c['incomplete_hours'],1,720)
    else:
        c['policy']='both'; c['max_count']=num('Maximum backup count',c['max_count'],1,1000000); c['max_age_days']=num('Maximum age (days)',c['max_age_days'],1,36500)
    print('Monitoring only: if a successful backup is not uploaded by its expected time + grace, DESTINATION can send a Telegram alert.')
    print('The SOURCE sends its schedule automatically. This does NOT schedule or start backups on SOURCE.')
    c['missing_alert']=yn('Enable missing-backup / heartbeat alerts',c['missing_alert'])
    if c['missing_alert']:
        if advanced:
            c['grace_minutes']=num('Allowed backup delay after scheduled time (minutes)',c['grace_minutes'],1,10080)
            c['heartbeat_timeout_minutes']=num('Heartbeat absence before alert (minutes)',c['heartbeat_timeout_minutes'],10,1440)
        print('For legacy sources without sync, use a fallback interval; synchronized sources override this for monitoring only.')
        if advanced and yn('Set manual fallback interval for a legacy SOURCE (optional)',False):
            c['expected_minutes']=num('Fallback expected backup interval (minutes; legacy source only)',c['expected_minutes'],1,525600)
        c['telegram']=telegram_prompt(c['telegram'],[(x,source(x)['telegram']) for x in source_names() if x!=n],destination=True)
        if not c['telegram']: print('WARNING: Alerts are logged only; Telegram is not enabled.')
    elif advanced:
        if yn('Configure optional received-backup notifications (not required)',bool(c['telegram'])):
            c['telegram']=telegram_prompt(c['telegram'],[(x,source(x)['telegram']) for x in source_names() if x!=n],destination=True)
        else: c['telegram']={}
    return c

def setup(a):
    install_base(a.skip_packages); ssh_service(); header('DESTINATION SETUP | machine storing backups'); advanced=menu_mode()
    old=root_cfg() if CONF.exists() else {}
    path=ask('Storage directory',old.get('storage','/backups'),lambda v:str(Path(v)))
    cleanup=ask('Daily cleanup time',old.get('cleanup','03:00'),cleanup_time) if advanced else old.get('cleanup','03:00')
    initialize(path,cleanup); print('DESTINATION host fingerprint (copy SHA256:... to SOURCE setup):'); host_fingerprint(True)
    print('SOURCE setup next: sudo bash topiko-backup.sh setup (on the other machine, choose SOURCE).')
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
def archive_stats(es):
    return {'count':len(es),'bytes':sum(p.stat().st_size for _,p,_ in es),'last':int(es[0][0]) if es else None}

def receiver_result(c,result):
    # Record only a validated upload attempt from the authenticated identity. No credentials or file paths.
    try: save(STATE/('result-'+ident(c['name'])+'.json'),{'result':result,'time':time.time()})
    except Exception as e: log(c['name']+' result metadata unavailable: '+str(e))

def read_receiver_result(c,es):
    p=STATE/('result-'+ident(c['name'])+'.json')
    r=load(p) if p.exists() else {}
    if r.get('result') in ('success','failed'): return r['result'],r.get('time')
    return ('success (stored archive)',es[0][0]) if es else ('unknown',None)

def receipt(meta): return {'status':'ok','job':meta['job'],'sha256':meta['sha256'],'size':meta['size']}
def header_validate(h):
    if type(h.get('version')) is not int or h.get('version')!=1 or h.get('op') not in ('ping','upload'): raise Error('Unsupported request.')
    if h['op']=='ping':
        if set(h)=={'op','version'}: return h
        if set(h)=={'op','version','stats'} and h['stats'] is True: return h
        if set(h)!={'op','version','monitor'}: raise Error('Invalid ping fields.')
        m=h['monitor']
        if not isinstance(m,dict) or set(m)!={'interval','cron','enabled','next_in','cron_ok','state','release'}: raise Error('Invalid monitoring fields.')
        if type(m['interval']) is not int or not 1<=m['interval']<=525600 or type(m['enabled']) is not bool or type(m['cron_ok']) is not bool: raise Error('Invalid monitoring values.')
        if not isinstance(m['cron'],str) or len(m['cron'])>256 or (m['cron'] and cron_expr(m['cron'])!=m['cron']): raise Error('Invalid monitoring schedule.')
        if m['next_in'] is not None and (type(m['next_in']) is not int or not 0<=m['next_in']<=8*366*86400): raise Error('Invalid next backup delay.')
        if not m['cron'] and (m['next_in'] is None or m['next_in']>m['interval']*60): raise Error('Invalid interval delay.')
        if not isinstance(m['state'],str) or m['state'] not in ('running','success','failed','idle','unknown') or not isinstance(m['release'],str) or not re.fullmatch(r'\d{1,5}\.\d{1,5}\.\d{1,5}',m['release']): raise Error('Invalid monitoring state.')
        return h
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
def monitor_file(n): return STATE/('heartbeat-'+ident(n)+'.json')
def get_heartbeat(n):
    p=monitor_file(n); return load(p) if p.exists() else {}

def record_heartbeat(c,m):
    # Independent monitoring lock; no retention, account, filesystem path or commands are controlled by the source.
    n=c['name']; t=time.time()
    with lock(STATE/('heartbeat-'+n+'.lock'),False):
        old=get_heartbeat(n)
        if old.get('received',0)>t-15: return False
        es=entries(c); anchor=es[0][2][2] if es else ''
        schedule=[m['interval'],m['cron'],m['enabled']]
        # Keep a missed deadline even if later attempts push the source's advertised next time forward.
        changed=old.get('schedule')!=schedule or old.get('anchor')!=anchor or 'due' not in old
        due=(t+m['next_in'] if m['next_in'] is not None else None) if changed else old.get('due')
        if not old and not anchor and m['enabled'] and m['state'] in ('failed','running') and due is not None: due=t
        save(monitor_file(n),{'received':t,'schedule':schedule,'anchor':anchor,'due':due,'report':m}); return True

def handle(conn):
    c=None; reservation=None; tmp=None; f=None; h=None; committed=False; start=time.monotonic(); timer=None
    def abort():
        try: conn.shutdown(socket.SHUT_RDWR)
        except OSError: pass
    try:
        pid,uid,gid=struct.unpack('3i',conn.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,struct.calcsize('3i'))); c=by_uid(uid)
        conn.settimeout(30); timer=threading.Timer(30,abort); timer.daemon=True; timer.start(); f=conn.makefile('rwb',buffering=0); h=header_validate(json_line(f)); timer.cancel(); timer=None
        if h['op']=='ping':
            reply={'status':'ok','source':c['name'],'version':1}
            if h.get('stats') is True:
                with source_lock(c):
                    c=source(c['name']); check_access(c,uid); reply['stats']=archive_stats(entries(c))
            if 'monitor' in h:
                c=source(c['name']); check_access(c,uid); accepted=record_heartbeat(c,h['monitor']); reply['monitor']='ok' if accepted else 'rate-limited'
            send_line(f,reply); return
        with source_lock(c):
            c=source(c['name']); check_access(c,uid); es=entries(c)
            # Idempotent receipt if the client lost the ACK after commit.
            for ts,p,m in es:
                if m[2]==h['job']:
                    if m[3]!=h['sha256'] or m[4]!=h['format'] or p.stat().st_size!=h['size'] or sha(p)!=h['sha256']: raise Error('Job ID collision or stored data integrity failure.')
                    committed=True; receiver_result(c,'success'); send_line(f,receipt(h)); return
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
            committed=True; receiver_result(c,'success')
            log(c['name']+' committed '+final.name+' bytes='+str(h['size']))
            send_line(f,receipt(h))
            try: retention(c)
            except Exception as e: log(c['name']+' retention error: '+str(e))
            if c['telegram'].get('success'): notify(c['telegram'],telegram_message('Backup received','✅',c['name'],[('📦 Size',human_size(h['size'])),('Integrity','SHA256 verified'),('Status','Stored')]))
    except Exception as e:
        if c and h and h.get('op')=='upload' and not committed: receiver_result(c,'failed')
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
def monitoring_issues(c,h,es,t):
    issues={}; last=es[0][0] if es else c['registered']; anchor=es[0][2][2] if es else ''; grace=c.get('grace_minutes',60)*60
    if not h:
        # Legacy fallback. No heartbeat alert until this source has actually synced at least once.
        if t>last+c['expected_minutes']*60+grace: issues['backup']='No successful backup received within fallback interval + grace (legacy / not yet synchronized).'
        return issues
    m=h['report']; fresh=t-h['received']<=c.get('heartbeat_timeout_minutes',20)*60
    if not fresh: issues['heartbeat']='SOURCE heartbeat missing; possible shutdown, network outage or monitoring service failure (cause unknown).'
    elif m['enabled'] and not m['cron_ok']: issues['cron']='SOURCE reports backup Cron service inactive.'
    # Remote enable/disable is informational and does not change local upload permissions.
    if not m['enabled']: return issues
    if h.get('anchor')!=anchor:
        # A newer archive arrived since the last heartbeat. Avoid a false alert until sync catches up.
        due=last+(m['interval'] if not m['cron'] else c['expected_minutes'])*60
    else: due=h.get('due')
    if due is None: issues['schedule']='SOURCE reports no next scheduled time; inspect its custom Cron expression.'
    elif t>due+grace: issues['backup']='No successful backup uploaded by expected schedule + grace. '+('SOURCE reports '+m['state']+'.' if fresh else 'SOURCE status is stale.')
    return issues

def monitor():
    with lock(STATE/'monitor.lock',False):
        for n in source_names():
            try:
                c=source(n)
                if c.get('disabled') or not c['missing_alert']: continue
                t=time.time(); es=entries(c); h=get_heartbeat(n); issues=monitoring_issues(c,h,es,t)
                p=STATE/('alert-'+n+'.json'); st=load(p) if p.exists() else {}; old=st.get('issues',{}); new={}
                for kind,msg in issues.items():
                    prev=old.get(kind,{}); state=dict(prev)
                    if not prev or prev.get('recovering') or t-prev.get('attempt',0)>=(86400 if prev.get('delivered') else 900):
                        text='TopikoBackup ALERT | '+n+' | '+msg; log(text); state={'attempt':t,'delivered':notify(c['telegram'],telegram_message({'backup':'Missing backup','heartbeat':'Heartbeat missing','cron':'Cron service alert','schedule':'Schedule alert'}.get(kind,'Monitoring alert'),'⚠️',n,[('Reason',msg),('Next reminder','24 hours if unresolved')]))}
                    new[kind]=state
                for kind,prev in old.items():
                    if kind in issues: continue
                    if prev.get('delivered') or prev.get('recovering'):
                        if not prev.get('recovering') or t-prev.get('attempt',0)>=900:
                            text='TopikoBackup RECOVERY | '+n+' | '+kind+' alert cleared.'; log(text)
                            if not notify(c['telegram'],telegram_message('Recovered','✅',n,[('Alert',kind),('Status','Cleared')])): new[kind]={'attempt':t,'recovering':True,'delivered':True}
                        else: new[kind]=prev
                save(p,{'issues':new})
            except Exception as e: log(n+' monitor error: '+str(e))

def show_monitor(n=None):
    for name in ([n] if n else source_names()):
        c=source(name); h=get_heartbeat(name); es=entries(c); t=time.time()
        print(name+' | Alerts: '+('enabled' if c['missing_alert'] else 'disabled')+' | grace: '+str(c.get('grace_minutes',60))+' min')
        if h:
            m=h['report']; print('  Last heartbeat (local):',display_time(h['received']),'| age:',int(max(0,t-h['received'])),'s')
            print('  Reported schedule:',m['cron'] or str(m['interval'])+' min','| enabled:',m['enabled'],'| Cron active:',m['cron_ok'],'| state:',m['state'])
            print('  Tracked deadline before grace (local):',display_time(h.get('due')))
        else: print('  No synchronized status yet. Legacy fallback:',c['expected_minutes'],'min')
        for msg in monitoring_issues(c,h,es,t).values(): print('  WARNING:',msg)
def status(detailed=True):
    print('\n'+color_text('BACKUP OVERVIEW — stored archives | server local time','36;1'))
    print('Storage:',root_cfg()['storage'],'| Receiver:',status_label(subprocess.run(['systemctl','is-active',UNIT],capture_output=True,text=True).stdout.strip()))
    count=0; size=0; unknown=0; ns=source_names()
    for n in ns:
        c=source(n); enabled=status_label('disabled' if c.get('disabled') else 'active')
        try: es=entries(c); q=archive_stats(es); result,at=read_receiver_result(c,es)
        except Exception as e:
            unknown+=1; print(n,'|',enabled,'| unknown | statistics unavailable:',str(e)); continue
        count+=q['count']; size+=q['bytes']; h=get_heartbeat(n); last=display_time(q['last']); result_text=status_label(result)
        if not detailed:
            print(n,'|',enabled,'|',q['count'],'backups |',human_size(q['bytes']),'| Last:',last,'|',result_text)
            continue
        fields=[('Upload permission',enabled),('SSH user',c['user']),('Stored backups',q['count']),('Total archive size',human_size(q['bytes'])),('Latest stored archive',last),('Latest archive size',human_size(es[0][1].stat().st_size) if es else '-'),('Last receiver result',result_text),('Receiver result time',display_time(at))]
        if h:
            fields.extend([('Reported SOURCE state',status_label(h['report']['state'])),('Last heartbeat',display_time(h['received'])),('Reported state freshness','fresh' if time.time()-h['received']<=c.get('heartbeat_timeout_minutes',20)*60 else 'stale')])
        detail_box(n,fields)
    print('Total:',len(ns),'sources |',str(count)+('+' if unknown else ''),'backups |',human_size(size)+('+' if unknown else ''), '(partial)' if unknown else '')
    print('')
def show_list(n):
    c=source(n)
    for ts,p,m in entries(c): print(p.name,'|',human_size(p.stat().st_size),'|',display_time(ts))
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
    print('OK: Incoming uploads '+('disabled' if value else 'enabled')+' for '+n+'; configuration and archives retained.')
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
def uninstall_confirm():
    header('COMPLETE UNINSTALL | backup archives will be preserved')
    print('UNINSTALL WARNING: This removes configuration, profiles, credentials, SSH pins, schedules, logs and installed executables for this role.')
    print('Existing backup archives are retained separately; new installation requires setup and fresh SSH registration.')
    print('To pause without losing settings, choose Enable/Disable in the main menu instead.')
    return ask('Type UNINSTALL exactly to confirm (or CANCEL)', 'CANCEL',lambda v:choice(v,['UNINSTALL','CANCEL']))=='UNINSTALL'

def remove_private_tree(p):
    if not p.exists() and not p.is_symlink(): return
    s=p.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o077: raise Error('Unsafe application directory; refusing removal: '+str(p))
    shutil.rmtree(p)

def remove_common():
    CRON.unlink(missing_ok=True)
    for p in (LOG,*[Path(str(LOG)+'.'+str(i)+'.gz') for i in range(1,6)],Path(str(LOG)+'.1.gz.tmp')): p.unlink(missing_ok=True)
    remove_private_tree(BASE); remove_private_tree(STATE)
    Path(str(BIN)+'.previous').unlink(missing_ok=True)
    # Remove only the alias created by this release, not arbitrary binaries.
    alias=Path('/usr/local/sbin/topiko-backup')
    if ROLE=='server' and alias.is_symlink() and alias.resolve()==BIN: alias.unlink()
    BIN.unlink(missing_ok=True)
    ROLE_FILE.unlink(missing_ok=True)
    print('OK: TopikoBackup uninstalled. Fresh setup is required.')

def remove_ssh_block():
    p=SSH_CONFIG
    if not p.exists() and not p.is_symlink(): return
    st=p.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_uid!=0 or st.st_mode&0o022: raise Error('Unsafe sshd_config; inspect manually.')
    original=p.read_bytes(); text=original.decode()
    if SSH_START not in text and SSH_END not in text: return
    rules=SSH_START+'\nMatch Group '+GROUP+'\n'+''.join('    '+k+' '+v+'\n' for k,v in SSH_RULES.items())+'Match all\n'+SSH_END+'\n'
    if text.count(SSH_START)!=1 or text.count(SSH_END)!=1 or rules not in text: raise Error('Topiko SSH block was modified; remove only that block manually after disabling managed accounts.')
    candidate=text.replace(rules,'',1).encode(); service='ssh' if exists('apt-get') else 'sshd'
    fd,tmp=tempfile.mkstemp(prefix='.topiko-uninstall-',dir=str(p.parent))
    try:
        with os.fdopen(fd,'wb') as f: f.write(candidate); f.flush(); os.fsync(f.fileno())
        run(['/usr/sbin/sshd','-t','-f',tmp]); atomic(p,candidate,stat.S_IMODE(st.st_mode))
        try:
            if exists('restorecon'): run(['restorecon',p])
            run(['/usr/sbin/sshd','-t']); run(['systemctl','reload',service])
        except Exception:
            atomic(p,original,stat.S_IMODE(st.st_mode)); subprocess.run(['systemctl','reload',service]); raise Error('SSH configuration rollback performed; uninstall not completed.')
    finally: os.unlink(tmp)

def uninstall():
    if not uninstall_confirm(): return False
    exclusive_lifecycle()
    configs=[source(n) for n in source_names()]
    try: group=grp.getgrnam(GROUP)
    except KeyError: group=None
    expected={c['user'] for c in configs}
    if group:
        members=set(group.gr_mem)|{u.pw_name for u in pwd.getpwall() if u.pw_gid==group.gr_gid}
        if members-expected: raise Error('Unmanaged upload-group accounts detected; no accounts removed. Inspect first.')
    for c in configs:
        try: p=pwd.getpwnam(c['user'])
        except KeyError: continue
        if not group or p.pw_uid!=c['uid'] or p.pw_gid!=group.gr_gid or p.pw_dir!=str(account_home(c)) or p.pw_shell!=str(BIN): raise Error('Managed account identity differs; refusing removal: '+c['user'])
    CRON.unlink(missing_ok=True)
    if UNITFILE.exists(): run(['systemctl','disable','--now',UNIT])
    elif subprocess.run(['systemctl','is-active','--quiet',UNIT]).returncode==0: run(['systemctl','stop',UNIT])
    for c in configs:
        c['disabled']=True; save(sfile(c['name']),c); write_authorized(c)
    preserved=None
    if CONF.exists():
        root=secure_path(root_cfg()['storage'])
        if (root/'.topiko-vault').read_text()!='TopikoBackup vault v1\n': raise Error('Vault marker invalid; cannot safely preserve archives.')
        for c in configs:
            src=storage(c)
            if not src.exists(): continue
            private_dir(src)
            if preserved is None:
                preserved=private_dir(root/('.preserved-'+stamp()+'-'+uuid.uuid4().hex[:8])); print('[INFO] Preserving vault in '+str(preserved))
            os.rename(src,preserved/c['name']); fsync_dir(root); fsync_dir(preserved)
        if preserved: print('OK: Destination archives and metadata preserved at '+str(preserved))
        else: print('[INFO] No registered archive directories found; existing vault contents are untouched.')
    for c in configs:
        try: pwd.getpwnam(c['user'])
        except KeyError: pass
        else: run(['userdel',c['user']])
        h=account_home(c)
        if h.exists():
            s=h.lstat()
            if not stat.S_ISDIR(s.st_mode) or s.st_uid!=0 or s.st_mode&0o022: raise Error('Unsafe managed account home: '+str(h))
            shutil.rmtree(h)
    remove_ssh_block()
    if group: run(['groupdel',GROUP])
    if HOMES.is_dir() and not any(HOMES.iterdir()): HOMES.rmdir()
    UNITFILE.unlink(missing_ok=True); run(['systemctl','daemon-reload'])
    remove_common(); return True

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
        if version_tuple(v)<(1,1,0):
            for n in source_names():
                c=source(n); c.pop('grace_minutes',None); c.pop('heartbeat_timeout_minutes',None); save(sfile(n),c)
        print('OK: Previous executable restored; configuration retained (new monitoring options reset if returning to legacy).')
def menu():
    while True:
        header('DESTINATION MANAGER | receives backups'); status(False); update_notice(); print(color_text('MANAGEMENT MENU','36;1')); print('1 Register a SOURCE server (SSH public key)\n2 Edit registered source / retention policy\n3 List stored backup archives\n4 Export archive for recovery (admin only)\n5 Verify stored archive checksums\n6 Run retention cleanup now\n7 Enable / disable uploads from a registered source\n8 Receiver status and logs\n9 Show DESTINATION SSH host fingerprint\n10 Diagnose & repair receiver installation\n11 Check updates / rollback\n12 Complete uninstall (preserve archives)\n13 Test Telegram notification\n14 Show monitoring / synchronized schedules\n15 Show command help\n16 Detailed backup status\n0 Exit')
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
            elif opt=='9': host_fingerprint(True)
            elif opt=='10': repair()
            elif opt=='11':
                if update_menu(): return
            elif opt=='12':
                if uninstall(): return
            elif opt=='13':
                n=choose_source(); telegram_test(source(n)['telegram'],n)
            elif opt=='14': show_monitor()
            elif opt=='15': run([str(BIN),'--help'])
            elif opt=='16': status()
            else: print('Invalid option.')
        except Exception as e: downgrade_lifecycle(); print('ERROR:',e); log('Menu: '+str(e))
def main():
    if os.geteuid()!=0: return bridge()
    ap=argparse.ArgumentParser(prog='topiko-backup-server',description='TopikoBackup destination manager'); ap.add_argument('--version',action='version',version=VERSION); sp=ap.add_subparsers(dest='cmd')
    p=sp.add_parser('setup',help='Install or configure this machine'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('init',help='Initialize destination noninteractively'); p.add_argument('--storage',default='/backups'); p.add_argument('--cleanup',default='03:00'); p.add_argument('--skip-packages',action='store_true')
    p=sp.add_parser('register',help='Register a SOURCE identity and retention policy'); p.add_argument('--file',help='Noninteractive JSON source registration'); p.add_argument('--advanced',action='store_true')
    p=sp.add_parser('update',help='Install a local file with independently trusted SHA256'); p.add_argument('file'); p.add_argument('sha256')
    p=sp.add_parser('check-updates',help='Check GitHub for newer release'); p.add_argument('--quiet',action='store_true')
    p=sp.add_parser('trust-release-key',help='Enroll release public key (advanced recovery)'); p.add_argument('file')
    sp.add_parser('update-github',help='Install signed GitHub release after confirmation'); sp.add_parser('rollback',help='Restore previous executable')
    descriptions={'list':'List stored archives','verify':'Verify stored SHA256','enable':'Allow registered source uploads','disable':'Block registered source uploads','config':'Edit source policy and monitoring','telegram-test':'Test Telegram delivery'}
    for cmd in descriptions:
        p=sp.add_parser(cmd,help=descriptions[cmd]); p.add_argument('source')
    p=sp.add_parser('monitor-status',help='Show synchronized schedules and heartbeat status'); p.add_argument('source',nargs='?')
    p=sp.add_parser('export',help='Export stored archive for admin recovery'); p.add_argument('source'); p.add_argument('filename'); p.add_argument('destination')
    for cmd,h in {'status':'Show detailed destination backup statistics','logs':'Show recent logs','repair':'Repair receiver installation','maintenance':'Apply retention cleanup','monitor':'Evaluate missing backup and heartbeat alerts','fingerprint':'Print DESTINATION host fingerprint','daemon':'Internal restricted receiver','uninstall':'Remove program and configuration; preserve archives'}.items(): sp.add_parser(cmd,help=h)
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
    elif a.cmd=='telegram-test': telegram_test(source(a.source)['telegram'],a.source)
    elif a.cmd=='export': export(a.source,a.filename,a.destination)
    elif a.cmd=='enable': set_disabled(a.source,False)
    elif a.cmd=='disable': set_disabled(a.source,True)
    elif a.cmd=='maintenance': maintenance()
    elif a.cmd=='monitor': monitor(); background_check()
    elif a.cmd=='monitor-status': show_monitor(a.source)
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

"""

try:
    selected=dispatch()
    if isinstance(selected,int): sys.exit(selected)
    # Reuse the isolated process; Python runtime defines ROLE, main and helpers.
    exec(compile(SOURCE_RUNTIME if selected=='client' else DESTINATION_RUNTIME,'topiko-'+selected,'exec'),globals())
except (KeyboardInterrupt,EOFError,BrokenPipeError): sys.exit(1)
except Exception as exc:
    print(('ERROR: '+str(exc)) if os.geteuid()==0 else 'TopikoBackup request rejected.',file=sys.stderr); sys.exit(1)

__TOPIKO_PY__
