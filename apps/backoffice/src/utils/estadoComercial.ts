export function etiquetaEstadoComercial(estado:string):string {
 const e=estado.toUpperCase();
 const etiquetas:Record<string,string>={VENCIDA:'Anulada',CANCELADA:'Anulada',ANULADA:'Anulada',REQUIERE_REVISION:'Observada',OBSERVADA:'Observada',RECHAZADA:'Rechazada',PENDIENTE:'Pendiente',VIGENTE:'Vigente',CONVERTIDA:'Convertida',CONTRATADA:'Contratada',ESTADOS_MIXTOS:'Estados por lote'};
 return etiquetas[e]??estado;
}
