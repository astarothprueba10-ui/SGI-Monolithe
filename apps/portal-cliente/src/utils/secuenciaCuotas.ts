import type {PortalOpcionCuota} from '../types/portal-vouchers';
export const fechaDMY=(iso:string)=>/^\d{4}-\d{2}-\d{2}$/.test(iso)?iso.split('-').reverse().join('/'):iso;
export function siguienteCuota(cuotas:PortalOpcionCuota[]){
 return [...cuotas].filter(c=>c.saldo>0&&!c.enRevision).sort((a,b)=>a.numero-b.numero||a.idCuota-b.idCuota)[0]??null;
}
export function inicioPagoCuota(vencimiento:string){
 const d=new Date(vencimiento+'T00:00:00Z');d.setUTCDate(d.getUTCDate()-7);return d.toISOString().slice(0,10);
}
export function modalidadCuota(c:PortalOpcionCuota,corte:string):'CUOTA'|'ADELANTO'{
 return corte>=inicioPagoCuota(c.fechaVencimiento)?'CUOTA':'ADELANTO';
}
