/** Selección referencial de cuotas completas del plan vigente; no registra pagos. */
export interface CuotaReferenciaPrepago {
 numero:number; vencimiento:string; importe:number; capital:number; saldo:number; abonado:number; estado:string;
}
export interface OpcionCuotasPrepago {
 cantidad:number; importe:number; numeros:number[];
}
const centavos=(n:number)=>Math.round(n*100);
export const fechaLima=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
export function cuotasFuturasCompletas(cuotas:CuotaReferenciaPrepago[],corte:string) {
 return cuotas.filter(c=>c.estado==='PENDIENTE'&&c.vencimiento>corte&&
  Number.isFinite(c.importe)&&Number.isFinite(c.capital)&&c.capital>0&&c.importe>0&&
  centavos(c.saldo)===centavos(c.importe)&&centavos(c.abonado)===0)
  .sort((a,b)=>a.vencimiento.localeCompare(b.vencimiento)||a.numero-b.numero);
}
export function opcionesCuotas(cuotas:CuotaReferenciaPrepago[],corte:string,adelanto:boolean):OpcionCuotasPrepago[] {
 const futuras=cuotasFuturasCompletas(cuotas,corte);
 const capital=futuras.reduce((s,c)=>s+centavos(c.capital),0);
 let total=0;
 return futuras.map((c,i)=>{
  total+=centavos(c.importe);
  return {cantidad:i+1,importe:total/100,numeros:futuras.slice(0,i+1).map(q=>q.numero)};
 }).filter(o=>adelanto||centavos(o.importe)<capital);
}
