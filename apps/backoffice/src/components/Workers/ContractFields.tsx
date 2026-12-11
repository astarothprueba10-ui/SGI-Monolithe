import {Input,Select,FieldLabel} from '../ui/Field';
import {getPeruTodayDateString} from './workerDateUtils';
import {endDate,minimumContractStart,type ContractMode} from './contractPolicy';
export interface ContractFormValue {modalidad:ContractMode|'';duracion:string;fechaFin:string;motivo:string}
export const emptyContract=():ContractFormValue=>({modalidad:'',duracion:'6',fechaFin:'',motivo:''});
export function contractEnd(value:ContractFormValue,start:string){return value.modalidad==='DETERMINADO'?(value.duracion==='personalizado'?value.fechaFin:endDate(start,Number(value.duracion))):null}
export function ContractFields({value,onChange,start,busy,initial=false,today=getPeruTodayDateString()}:{value:ContractFormValue;onChange:(value:ContractFormValue)=>void;start:string;busy:boolean;initial?:boolean;today?:string}){
 return <div className="space-y-4 rounded-lg border border-brand-100 bg-brand-50/40 p-4">
  <div><h3 className="text-sm font-semibold text-brand-900">Información contractual</h3><p className="mt-1 text-xs text-brand-500">La vigencia del contrato determina el acceso al sistema. {initial?'El inicio coincide con la fecha de ingreso.':''}</p></div>
  <div><FieldLabel>Modalidad de contratación *</FieldLabel><Select value={value.modalidad} disabled={busy} onChange={e=>onChange({...value,modalidad:e.target.value as ContractFormValue['modalidad']})}><option value="">Seleccionar modalidad</option><option value="DETERMINADO">Plazo determinado</option><option value="INDETERMINADO">Plazo indeterminado</option></Select></div>
  {value.modalidad==='DETERMINADO'&&<div className="grid gap-3 sm:grid-cols-2"><div><FieldLabel>Duración *</FieldLabel><Select value={value.duracion} disabled={busy} onChange={e=>onChange({...value,duracion:e.target.value})}>{[1,3,6,12,24].map(n=><option key={n} value={n}>{n} {n===1?'mes':'meses'}</option>)}<option value="personalizado">Fecha personalizada</option></Select></div><div><FieldLabel>Vencimiento *</FieldLabel><Input type="date" min={minimumContractStart(today,start)} max="9999-12-31" value={contractEnd(value,start)??''} disabled={busy||value.duracion!=='personalizado'} onChange={e=>onChange({...value,fechaFin:e.target.value})}/><p className="mt-1 text-xs text-brand-500">No puede ser anterior a hoy ni al inicio. El vencimiento es inclusivo.</p></div></div>}
  {value.modalidad==='INDETERMINADO'&&<p className="text-xs text-brand-600">Sin vencimiento programado. Se mantienen las restricciones laborales y administrativas.</p>}
  <div><FieldLabel>{initial?'Observaciones del contrato (opcional)':'Motivo del registro o renovación *'}</FieldLabel><textarea value={value.motivo} maxLength={1000} rows={3} disabled={busy} onChange={e=>onChange({...value,motivo:e.target.value})} className="w-full rounded-md border border-brand-200 bg-white px-3 py-2 text-sm"/></div>
 </div>
}
