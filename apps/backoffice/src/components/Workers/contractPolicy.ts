export type ContractMode='DETERMINADO'|'INDETERMINADO';
export type ContractState='PENDIENTE_REGULARIZACION'|'SIN_CONTRATO'|'PENDIENTE_INICIO'|'VIGENTE'|'POR_VENCER'|'VENCIDO'|'INDETERMINADO'|'TERMINADO';
export interface ContractSummary {idTrabajador:number;idPersona:number;estado:ContractState;fechaInicio:string|null;fechaFin:string|null;modalidad:ContractMode|null;fechaIngreso:string;accesoLaboral:boolean;siguienteInicio:string|null}
export interface ContractPeriod {idContrato:number;modalidad:ContractMode;fechaInicio:string;fechaFin:string|null;fechaTerminacion:string|null;motivo:string;idUsuarioRegistro:number;nombreUsuarioRegistro?:string|null;fechaRegistro:string}
export interface ContractHistory {resumen:ContractSummary;contratos:ContractPeriod[]}
export interface ContractInput {modalidad:ContractMode;fechaInicio:string;fechaFin:string|null;motivo:string}
export const contractLabels:Record<ContractState,string>={PENDIENTE_REGULARIZACION:'Sin contrato vigente',SIN_CONTRATO:'Sin contrato',PENDIENTE_INICIO:'Pendiente de inicio',VIGENTE:'Vigente',POR_VENCER:'Por vencer',VENCIDO:'Vencido',INDETERMINADO:'Indeterminado',TERMINADO:'Terminado'};
export function validDate(value:string){if(!/^\d{4}-\d{2}-\d{2}$/.test(value)||value<'0001-01-01')return false;const d=new Date(value+'T12:00:00Z');return !Number.isNaN(d.getTime())&&d.toISOString().slice(0,10)===value}
export function endDate(start:string,months:number):string{
 if(!validDate(start)||!Number.isSafeInteger(months)||months<1||months>120)return '';
 const d=new Date(start+'T12:00:00Z'),day=d.getUTCDate();d.setUTCDate(1);d.setUTCMonth(d.getUTCMonth()+months);const last=new Date(d);last.setUTCMonth(last.getUTCMonth()+1,0);d.setUTCDate(Math.min(day,last.getUTCDate()));d.setUTCDate(d.getUTCDate()-1);return d.toISOString().slice(0,10);
}
export function nextDay(date:string):string{if(!validDate(date))return '';const d=new Date(date+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+1);return d.toISOString().slice(0,10)}
export function minimumContractStart(today:string,earliest:string){return earliest>today?earliest:today}
export function validateContract(input:ContractInput,min:string,today:string=min):string|null{
 if(input.fechaInicio<today)return 'La fecha de inicio no puede ser anterior a hoy (hora de Perú).';
 if(input.fechaFin!==null&&input.fechaFin<today)return 'El vencimiento no puede ser anterior a hoy (hora de Perú).';
 if(!validDate(input.fechaInicio)||input.fechaInicio<min)return 'La fecha de inicio debe ser igual o posterior al mínimo permitido.';
 if(input.modalidad==='DETERMINADO'&&(!input.fechaFin||!validDate(input.fechaFin)||input.fechaFin<input.fechaInicio))return 'Ingresa una fecha de vencimiento válida, posterior o igual al inicio.';
 if(input.modalidad==='INDETERMINADO'&&input.fechaFin!==null)return 'Un contrato indeterminado no tiene fecha de vencimiento.';
 if(!input.motivo.trim()||input.motivo.trim().length>1000)return 'Registra el motivo u observación contractual.';
 return null;
}
export function contractBlocksActivation(c:ContractSummary|null|undefined){return !!c&&['SIN_CONTRATO','PENDIENTE_INICIO','VENCIDO','TERMINADO','PENDIENTE_REGULARIZACION'].includes(c.estado)}
