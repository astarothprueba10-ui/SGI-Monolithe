/** Correspondencia por vencimiento: la numeración local de la proyección nunca identifica una cuota contractual. */
export type CuotaComparacion={numero:number;fecha:string;capital:number;interes:number;importe:number};
export function compararPorVencimiento<A extends CuotaComparacion,B extends CuotaComparacion>(actual:A[],propuesta:B[],modo:'REDUCIR_CUOTA'|'REDUCIR_PLAZO'|'LIQUIDACION_TOTAL') {
 const orden=[...actual].sort((a,b)=>a.fecha.localeCompare(b.fecha));
 const nuevas=[...propuesta].sort((a,b)=>a.fecha.localeCompare(b.fecha));
 if(!orden.length||new Set(orden.map(c=>c.fecha)).size!==orden.length||new Set(nuevas.map(c=>c.fecha)).size!==nuevas.length) return null;
 if(modo==='LIQUIDACION_TOTAL'?nuevas.length!==0:modo==='REDUCIR_CUOTA'?nuevas.length!==orden.length:!nuevas.length||nuevas.length>orden.length) return null;
 // Reducir plazo solo elimina obligaciones al final; nunca reasignar por índice si las fechas no coinciden.
 if(nuevas.some((c,i)=>c.fecha!==orden[i]?.fecha)) return null;
 return orden.map((c,i)=>({actual:c,propuesta:nuevas[i]??null}));
}
