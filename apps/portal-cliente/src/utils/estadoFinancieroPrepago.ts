import {siguienteCuota} from './secuenciaCuotas';
import type {PortalCronogramaOperacion} from '../types/portal-cronograma';
import type {ResumenPrepago,AtencionPrepago} from '../types/portal-prepago';
import type {PortalVoucher,PortalOpcionOperacion,DestinoVoucher} from '../types/portal-vouchers';
const cents=(n:number)=>Math.round(n*100);
export function saldoVersionado(r:ResumenPrepago):number {
 return (cents(r.saldoExigible)+cents(r.inicialPorConciliar))/100;
}
export function avanceCapital(r:ResumenPrepago):number|null {
 if(r.capitalPendiente==null||!Number.isFinite(r.capitalPendiente)||!Number.isFinite(r.capitalContractual)
 ||r.capitalContractual<=0||r.capitalPendiente<0||r.capitalPendiente>r.capitalContractual
 ||!['ACTIVO','COMPLETADO'].includes(r.estadoPlan))return null;
 return (cents(r.capitalContractual)-cents(r.capitalPendiente))*100/cents(r.capitalContractual);
}
export function liquidacionVersionada(r:ResumenPrepago):boolean {
 return r.estadoPlan==='COMPLETADO'&&avanceCapital(r)===100&&r.interesesPendientes===0
 &&r.saldoExigible===0&&r.inicialPorConciliar===0&&r.pagosConfirmadosSinAplicar===0
 &&r.versiones.filter(v=>v.vigente).length===1&&r.versiones.some(v=>v.vigente&&v.idPlan===r.idPlan&&v.estado==='COMPLETADO');
}
export function progresoOperacion(o:PortalCronogramaOperacion):number|null {
 const p=o.financiamiento;
 if(!p||o.estadoVenta==='ANULADA')return null;
 if(p.prepago)return avanceCapital(p.prepago);
 if(p.capitalFinanciado<=0||!['ACTIVO','COMPLETADO'].includes(o.estadoPlan??'')||
 o.cuotas.length!==p.numeroCuotas||o.cuotas.reduce((n,c)=>n+cents(c.capital),0)!==cents(p.capitalFinanciado))return null;
 if(o.cuotas.some(c=>['ANULADA','SUSTITUIDA'].includes(c.estadoCalculado)||
 (c.estadoCalculado==='PAGADA'?(cents(c.saldoCuota)!==0||cents(c.abonadoConfirmado)!==cents(c.montoCuota)):
 (cents(c.saldoCuota)!==cents(c.montoCuota)||cents(c.abonadoConfirmado)!==0))))return null;
 return o.cuotas.filter(c=>c.estadoCalculado==='PAGADA').reduce((n,c)=>n+cents(c.capital),0)*100/cents(p.capitalFinanciado);
}
export function destinoReintentoSeguro(v:PortalVoucher,ops:PortalOpcionOperacion[]):{idVenta:number;destino:DestinoVoucher;idCuota:number|null;motivo:string}|undefined {
 if(v.estadoVoucher!=='RECHAZADO'||v.destino==='PREPAGO'||v.idPlan==null)return;
 const op=ops.find(o=>o.idVenta===v.idVenta&&o.planActivo&&o.idPlan===v.idPlan);
 if(!op)return;
 const siguiente=siguienteCuota(op.cuotas);
 const cuota=siguiente?.idCuota===v.idCuota?siguiente:null;
 if(v.destino==='CUOTA'?(!cuota||cuota.saldo<=0||cuota.enRevision):op.saldoInicial<=0)return;
 return {idVenta:v.idVenta,destino:v.destino,idCuota:v.destino==='CUOTA'?cuota!.idCuota:null,motivo:v.motivoRechazo??'Consulta con Finanzas.'};
}
export function textoAtencion(a:AtencionPrepago,codigoVenta:string):string {
 return ['MONOLITHE — Resumen informativo de atención','No constituye contrato, cotización vinculante, recibo ni constancia de pago.',
 'Venta: '+codigoVenta,'Solicitud: '+a.idSolicitud,'Modalidad: '+a.modalidad,
 'Capital referencial: '+(a.montoReferencial==null?'Por evaluar':'S/ '+a.montoReferencial.toFixed(2)),
 'Estado: '+a.estado,'Revisión: '+a.versionRevision,'Actualización: '+a.actualizadoEn,
 'Mensaje de Finanzas: '+(a.mensajeFinanzas??'Sin mensaje registrado')].join('\n');
}

/** Rechazos históricos no son alertas activas si otro intento ya los sustituyó. */
export function rechazosAccionables(vouchers:PortalVoucher[],ops:PortalOpcionOperacion[]):PortalVoucher[]{
 return vouchers.filter(v=>!!destinoReintentoSeguro(v,ops)&&!vouchers.some(n=>
 n.idVoucher!==v.idVoucher&&n.idVenta===v.idVenta&&n.idPlan===v.idPlan&&n.destino===v.destino&&
 (v.destino==='INICIAL'||n.idCuota===v.idCuota)&&
 (n.estadoVoucher==='PENDIENTE'||n.idVoucher>v.idVoucher)));
}
