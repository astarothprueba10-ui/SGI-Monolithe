import {aMin,errorHorario} from '../../utils/horarioAsesores';
export type ModalidadRemuneracion='SUELDO_FIJO'|'SUELDO_COMISION'|'SOLO_COMISION'|'HONORARIOS_FIJOS';
export type CondicionInicial={modalidad:ModalidadRemuneracion|'';monto:string;entrada:string;salida:string;pausa:string;dias:boolean[];divisor:string};
export const condicionInicial=():CondicionInicial=>({modalidad:'',monto:'',entrada:'',salida:'',pausa:'0',dias:[true,true,true,true,true,false,false],divisor:'30'});
export function modalidadAplicable(asesor:boolean,servicios:boolean,seleccion:CondicionInicial['modalidad']):CondicionInicial['modalidad']{
 return asesor?seleccion:servicios?'HONORARIOS_FIJOS':'SUELDO_FIJO';
}
export function prepararCondicion(c:CondicionInicial,asesor:boolean,servicios:boolean,horario:string){
 const modalidad=modalidadAplicable(asesor,servicios,c.modalidad);
 if(!modalidad)return {error:'Selecciona la modalidad de remuneración.'} as const;
 if(modalidad==='SOLO_COMISION'&&(!asesor||!servicios))return {error:'La modalidad comercial independiente requiere el cargo de asesor y un acuerdo de prestación de servicios.'} as const;
 if(servicios!==!['SUELDO_FIJO','SUELDO_COMISION'].includes(modalidad))return {error:'La remuneración debe ser compatible con el vínculo seleccionado.'} as const;
 if(modalidad==='SOLO_COMISION')return {payload:{modalidad,monto:0,jornada:null}} as const;
 if(!/^\d{1,12}(\.\d{1,2})?$/.test(c.monto)||Number(c.monto)<=0)return {error:'Ingresa un importe mensual positivo, con hasta dos decimales.'} as const;
 if(servicios)return {payload:{modalidad,monto:c.monto,jornada:null}} as const;
 if(!horario)return {error:'Selecciona tiempo completo o medio tiempo.'} as const;
 const error=errorHorario(c);
 if(error)return {error} as const;
 const e=aMin(c.entrada),s=aMin(c.salida),p=Number(c.pausa),min=s-e-p;
 if(c.dias.length!==7||!c.dias.some(Boolean)||c.dias.filter(Boolean).length*min>2880)return {error:'Selecciona los días laborables; el total no puede superar 48 horas semanales.'} as const;
 if(!/^\d+$/.test(c.divisor)||Number(c.divisor)<1||Number(c.divisor)>31)return {error:'El divisor de remuneración debe estar entre 1 y 31.'} as const;
 return {payload:{modalidad,monto:c.monto,jornada:{minutos:c.dias.map(d=>d?min:0),entradas:c.dias.map(d=>d?e:-1),salidas:c.dias.map(d=>d?s:-1),pausas:c.dias.map(d=>d?p:0),divisor:Number(c.divisor)}}} as const;
}
