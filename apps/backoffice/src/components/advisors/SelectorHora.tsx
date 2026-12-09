import {useEffect,useState} from 'react';
import {a12,desde12,type PartesHora,type Periodo} from '../../utils/horarioAsesores';

const clase='min-w-0 w-full rounded-lg border border-brand-200 bg-white px-2 py-2 text-sm text-brand-900 focus:border-brand-600 focus:outline-none focus:ring-1 focus:ring-brand-600';
/** Tres selectores explícitos: el formato no depende del idioma del navegador. */
export function SelectorHora({etiqueta,accesible,valor,onChange,periodo='AM'}:{etiqueta:string;accesible?:string;valor:string;onChange:(valor:string)=>void;periodo?:Periodo}){
 const [borrador,setBorrador]=useState<PartesHora>(()=>a12(valor,periodo));
 useEffect(()=>{setBorrador(a12(valor,periodo));},[valor,periodo]);
 const partes=valor?a12(valor,periodo):borrador;
 const nombre=accesible??etiqueta;
 function cambiar(parcial:Partial<PartesHora>){
  const siguiente={...partes,...parcial};
  setBorrador(siguiente);
  onChange(desde12(siguiente));
 }
 return <div className="min-w-0"><span className="block text-xs font-medium text-brand-700">{etiqueta}</span>
  <div className="mt-1 grid min-w-0 grid-cols-3 gap-1">
   <select aria-label={nombre+' horas'} className={clase} value={partes.hora} onChange={e=>cambiar({hora:e.target.value})}><option value="">HH</option>{Array.from({length:12},(_,i)=><option key={i+1} value={String(i+1)}>{String(i+1).padStart(2,'0')}</option>)}</select>
   <select aria-label={nombre+' minutos'} className={clase} value={partes.minuto} onChange={e=>cambiar({minuto:e.target.value})}>{Array.from({length:60},(_,i)=>String(i).padStart(2,'0')).map(m=><option key={m} value={m}>{m}</option>)}</select>
   <select aria-label={nombre+' AM o PM'} className={clase} value={partes.periodo} onChange={e=>cambiar({periodo:e.target.value as Periodo})}><option value="AM">AM</option><option value="PM">PM</option></select>
  </div>
 </div>;
}
