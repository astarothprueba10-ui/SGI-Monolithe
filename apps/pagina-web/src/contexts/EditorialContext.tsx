import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { contactInfo as originalContact } from '../data/site';
type Copy = {titulo:string;subtitulo:string;contenido:string};
type Catalog = Record<string,Copy>;
const EditorialContext=createContext<Catalog>({});
const AssetsContext=createContext<Record<string,number>>({});
export function EditorialProvider({children}:{children:ReactNode}){
 const [sections,setSections]=useState<Catalog>({});
 const [assets,setAssets]=useState<Record<string,number>>({});
 useEffect(()=>{const c=new AbortController();const base=import.meta.env.VITE_API_URL||'http://localhost:8082';
 fetch(base.replace(/\/+$/,'')+'/api/public/paginas/contenido/codigo/INICIO',{signal:c.signal,cache:'no-store',credentials:'omit'}).then(r=>{if(!r.ok)throw Error('CMS no disponible');return r.json()}).then(data=>{
  if(c.signal.aborted||data?.codigo!=='INICIO'||!Array.isArray(data.secciones))return;
  const result:Catalog={};for(const s of data.secciones){if(typeof s?.codigo==='string'&&typeof s.titulo==='string'&&typeof s.subtitulo==='string'&&typeof s.contenido==='string')result[s.codigo]={titulo:s.titulo,subtitulo:s.subtitulo,contenido:s.contenido};}setSections(result);
 }).catch(()=>{});
 fetch(base.replace(/\/+$/,'')+'/api/public/web/activos',{signal:c.signal,cache:'no-store',credentials:'omit'}).then(r=>{if(!r.ok)throw Error('No hay catálogo de activos');return r.json()}).then((data:unknown)=>{if(c.signal.aborted||!data||typeof data!=='object'||Array.isArray(data))return;const result:Record<string,number>={};for(const [key,value] of Object.entries(data)){if(typeof value==='number'&&Number.isSafeInteger(value)&&value>0)result[key]=value;}setAssets(result)}).catch(()=>{});return()=>c.abort()},[]);
 return <EditorialContext.Provider value={sections}><AssetsContext.Provider value={assets}>{children}</AssetsContext.Provider></EditorialContext.Provider>
}
export function useEditorial(){return useContext(EditorialContext)}
export function safeHttps(value:string|undefined){try{const u=new URL(value||'');return u.protocol==='https:'&&!u.username&&!u.password?u.href:''}catch{return ''}}
export function useContactInfo(){const c=useEditorial(),a=c.CONTACTO_CANALES,b=c.CONTACTO_OFICINA;const whatsapp=a?a.subtitulo:originalContact.whatsapp;return {...originalContact,phone:a?a.titulo:originalContact.phone,whatsapp,email:a?a.contenido:originalContact.email,address:b?b.titulo:originalContact.address,schedule:b?b.subtitulo:originalContact.schedule,whatsappUrl:safeHttps(c.CONTACTO_ENLACES?.titulo)||originalContact.whatsappUrl,mapUrl:safeHttps(b?.contenido)}}

export function useWebAsset(slot:string){const assets=useContext(AssetsContext),rev=assets[slot];const base=import.meta.env.VITE_API_URL||'http://localhost:8082';return rev?base.replace(/\/+$/,'')+'/api/public/web/activos/'+encodeURIComponent(slot)+'?v='+rev:''}
