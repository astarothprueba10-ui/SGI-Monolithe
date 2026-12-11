export const claveLecturas=(usuario:number)=>'monolithe_portal_alertas_leidas_v1:'+usuario;
export const eventoLecturas='monolithe:alertas-leidas';
export function leerAlertas(usuario:number):string[]{try{const v:unknown=JSON.parse(localStorage.getItem(claveLecturas(usuario))??'[]');return Array.isArray(v)?v.filter((x):x is string=>typeof x==='string').slice(-10000):[]}catch{return []}}
export function marcarAlertas(usuario:number,ids:string[]):string[]{const next=[...new Set([...leerAlertas(usuario),...ids])].slice(-10000);try{localStorage.setItem(claveLecturas(usuario),JSON.stringify(next));window.dispatchEvent(new Event(eventoLecturas));}catch{}return next;}
export const claveRechazo=(id:number)=>'VOUCHER:'+id+':VOUCHER_RECHAZADO';
