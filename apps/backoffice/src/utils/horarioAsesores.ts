// Horas de reloj en Lima: el servidor recibe minutos desde medianoche, nunca texto AM/PM.
export type Periodo='AM'|'PM';
export type PartesHora={hora:string;minuto:string;periodo:Periodo};
export type HorarioBase={entrada:string;salida:string;pausa:string};
export type Dia=HorarioBase&{activo:boolean;personalizado:boolean};
export type JornadaPrevia={minutos:number[];entradas?:number[]|null;salidas?:number[]|null;pausas?:number[]|null};
export const aMin=(s:string)=>/^([01]\d|2[0-3]):[0-5]\d$/.test(s)?Number(s.slice(0,2))*60+Number(s.slice(3)):-1;
export const aHora=(n:number)=>Number.isInteger(n)&&n>=0&&n<1440?String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0'):'';
export function desde12(p:PartesHora):string {
 if(!/^(?:[1-9]|1[0-2])$/.test(p.hora)||!/^[0-5]\d$/.test(p.minuto)||(p.periodo!=='AM'&&p.periodo!=='PM'))return '';
 return aHora((Number(p.hora)%12+(p.periodo==='PM'?12:0))*60+Number(p.minuto));
}
export function a12(valor:string,periodo:Periodo='AM'):PartesHora{
 const n=aMin(valor);
 if(n<0)return {hora:'',minuto:'00',periodo};
 const h=Math.floor(n/60);
 return {hora:String(h%12||12),minuto:valor.slice(3),periodo:h<12?'AM':'PM'};
}
export function mostrarHora(n:number|null|undefined):string{
 const valor=n==null?'':aHora(n);
 if(!valor)return '—';
 const p=a12(valor);
 return p.hora.padStart(2,'0')+':'+p.minuto+' '+p.periodo;
}
export function errorHorario(d:HorarioBase):string|null{
 const e=aMin(d.entrada),s=aMin(d.salida),p=Number(d.pausa);
 if(e<0||s<0)return 'Selecciona hora de entrada y salida.';
 if(s<=e)return 'La salida debe ser posterior a la entrada el mismo día.';
 if(d.pausa.trim()===''||!Number.isInteger(p)||p<0||p>719)return 'El descanso debe ser un número entero de 0 a 719 minutos.';
 if(p>=s-e)return 'El descanso debe ser menor que el tiempo entre entrada y salida.';
 if(s-e-p>720)return 'La jornada efectiva no puede superar 12 horas al día.';
 return null;
}
export const duracion=(d:Dia)=>d.activo&&!errorHorario(d)?aMin(d.salida)-aMin(d.entrada)-Number(d.pausa):0;
export const valido=(d:Dia)=>!d.activo||!errorHorario(d);
const vacio:HorarioBase={entrada:'',salida:'',pausa:'0'};
function horarioPrevio(j:JornadaPrevia|undefined,i:number):HorarioBase{
 return {entrada:aHora(j?.entradas?.[i]??-1),salida:aHora(j?.salidas?.[i]??-1),pausa:String(j?.pausas?.[i]??0)};
}
export function horarioInicial(j?:JornadaPrevia):HorarioBase{
 const i=j?.minutos.findIndex((m,i)=>m>0&&!errorHorario(horarioPrevio(j,i)))??-1;
 return i>=0?horarioPrevio(j,i):{...vacio};
}
export function semanaInicial(j?:JornadaPrevia):Dia[]{
 const base=horarioInicial(j);
 return Array.from({length:7},(_,i)=>{
  const activo=j?j.minutos[i]>0:i<5;
  const previo=horarioPrevio(j,i);
  const personalizado=activo&&!!previo.entrada&&!!previo.salida&&(previo.entrada!==base.entrada||previo.salida!==base.salida||previo.pausa!==base.pausa);
  return {activo,personalizado,...(personalizado?previo:base)};
 });
}
export function aplicarBase(dias:Dia[],base:HorarioBase):Dia[]{
 return dias.map(d=>d.personalizado?d:{...d,...base});
}
export function resumenSemana(dias:Dia[]){
 const minutos=dias.map(duracion),total=minutos.reduce((a,b)=>a+b,0),incompletos=dias.filter(d=>!valido(d)).length;
 const error=incompletos?'Completa o corrige los horarios de los días laborables.':total<=0?'Selecciona al menos un día laborable.':total>2880?'La jornada supera el máximo de 48 horas semanales.':null;
 return {minutos,total,incompletos,error};
}
