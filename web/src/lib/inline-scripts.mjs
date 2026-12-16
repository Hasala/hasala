// @ts-check

export const JS_CLASS =
  "document.documentElement.classList.add('js');addEventListener('error',e=>{if(e.target.type=='module'||document.readyState!='complete'&&e.filename?.startsWith(origin+'/_astro/'))document.documentElement.classList.remove('js')},true)";

export const HERO_SEEN =
  "try{if(sessionStorage.getItem('hasala:hero'))document.documentElement.classList.add('hero-seen');else sessionStorage.setItem('hasala:hero','1')}catch(e){}";

export const INVITE_CODE = String.raw`if(/^\/i\/./.test(location.pathname)||location.hash.length>1){let c=document.documentElement.classList;c.add('has-code');addEventListener('error',()=>{c.contains('js')||document.querySelector('[data-code]:not([hidden])')||c.remove('has-code')},true)}`;

export const LINK_STATE = String.raw`{let c=document.documentElement.classList,k=location.pathname==='/freeze'?'freeze':location.pathname.endsWith('/leave')?'leave':'confirm',ok=0;try{ok=sessionStorage.getItem('hasala:done:'+k)==='1'?1:0}catch{}c.add(ok?'link-done':/^#[A-Za-z0-9_-]{43}$/.test(location.hash)?'link-token':'link-missing')}`;

export const JOINED_ERR = String.raw`if(new URLSearchParams(location.search).get('error'))document.documentElement.classList.add('joined-err')`;

export const INLINE_SCRIPTS = [JS_CLASS, HERO_SEEN, INVITE_CODE, LINK_STATE, JOINED_ERR];
