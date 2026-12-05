/** Importes de separación sin redondear céntimos; por defecto PEN para contratos actuales sin moneda en el DTO. */
export const moneySeparacion = (monto:number,moneda='PEN') =>
  new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda,minimumFractionDigits:2,maximumFractionDigits:2}).format(Number(monto));
export const fechaSeparacion = (fecha:string|null|undefined) =>
  fecha ? new Date(fecha).toLocaleDateString('es-PE',{timeZone:'America/Lima',day:'2-digit',month:'2-digit',year:'numeric'}) : '—';
