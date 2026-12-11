import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { contactInfo as originalContact } from '../data/site';
import {resolverWhatsApp} from '../lib/whatsapp';
type Copy = {titulo:string;subtitulo:string;contenido:string};
type Catalog = Record<string,Copy>;
const EditorialContext=createContext<Catalog>({});
const PublishedContext=createContext<unknown>(null);
const AssetsContext=createContext<Record<string,number>>({});
export function EditorialProvider({children}:{children:ReactNode}){
 const [sections,setSections]=useState<Catalog>({});
 const [published,setPublished]=useState<unknown>(null);
 const [assets,setAssets]=useState<Record<string,number>>({});
 useEffect(()=>{const c=new AbortController();const base=import.meta.env.VITE_API_URL||'http://localhost:8082';
 let loading=false,lastAttempt=0;
 const refresh=()=>{if(c.signal.aborted||loading||document.hidden||Date.now()-lastAttempt<2000)return;loading=true;lastAttempt=Date.now();
 fetch(base.replace(/\/+$/,'')+'/api/public/paginas/editorial/inicio',{signal:c.signal,cache:'no-store',credentials:'omit'}).then(r=>{if(!r.ok)throw Error('CMS no disponible');return r.json()}).then(data=>{
  if(c.signal.aborted||data?.codigo!=='INICIO'||!Array.isArray(data.secciones))return;
  setPublished(data);
  const result:Catalog={};for(const s of data.secciones){if(typeof s?.codigo==='string'&&typeof s.titulo==='string'&&typeof s.subtitulo==='string'&&typeof s.contenido==='string')result[s.codigo]={titulo:s.titulo,subtitulo:s.subtitulo,contenido:s.contenido};}setSections(result);
 }).catch(()=>{}).finally(()=>{loading=false});};
 refresh();window.addEventListener('focus',refresh);document.addEventListener('visibilitychange',refresh);
 const interval=window.setInterval(refresh,30000);
 fetch(base.replace(/\/+$/,'')+'/api/public/web/activos',{signal:c.signal,cache:'no-store',credentials:'omit'}).then(r=>{if(!r.ok)throw Error('No hay catálogo de activos');return r.json()}).then((data:unknown)=>{if(c.signal.aborted||!data||typeof data!=='object'||Array.isArray(data))return;const result:Record<string,number>={};for(const [key,value] of Object.entries(data)){if(typeof value==='number'&&Number.isSafeInteger(value)&&value>0)result[key]=value;}setAssets(result)}).catch(()=>{});return()=>{c.abort();window.removeEventListener('focus',refresh);document.removeEventListener('visibilitychange',refresh);window.clearInterval(interval)}},[]);
 return <PublishedContext.Provider value={published}><EditorialContext.Provider value={sections}><AssetsContext.Provider value={assets}>{children}</AssetsContext.Provider></EditorialContext.Provider></PublishedContext.Provider>
}
export function usePublishedEditorial(){return useContext(PublishedContext)}
export function useEditorial(){return useContext(EditorialContext)}
export function safeHttps(value:string|undefined){try{const u=new URL(value||'');return u.protocol==='https:'&&!u.username&&!u.password?u.href:''}catch{return ''}}
export function useContactInfo(){const c=useEditorial(),a=c.CONTACTO_CANALES,b=c.CONTACTO_OFICINA;const whatsapp=a?a.subtitulo:originalContact.whatsapp;return {...originalContact,phone:a?a.titulo:originalContact.phone,whatsapp,email:a?a.contenido:originalContact.email,address:b?b.titulo:originalContact.address,schedule:b?b.subtitulo:originalContact.schedule,whatsappUrl:resolverWhatsApp(c.CONTACTO_ENLACES?.titulo,whatsapp,originalContact.whatsapp),mapUrl:safeHttps(b?.contenido)}}

export function useWebAsset(slot:string){const assets=useContext(AssetsContext),rev=assets[slot];const base=import.meta.env.VITE_API_URL||'http://localhost:8082';return rev?base.replace(/\/+$/,'')+'/api/public/web/activos/'+encodeURIComponent(slot)+'?v='+rev:''}
