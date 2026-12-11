import {Wallet,Clock,Info} from 'lucide-react';
import {Input,Select,FieldLabel} from '../ui/Field';
import {modalidadAplicable,type CondicionInicial,type ModalidadRemuneracion} from './workerCompensationPolicy';
import {aMin} from '../../utils/horarioAsesores';
export function WorkerCompensationFields({value,onChange,asesor,servicios,busy,practicas}:{value:CondicionInicial;onChange:(v:CondicionInicial)=>void;asesor:boolean;servicios:boolean;busy:boolean;practicas:boolean}){
 const modalidad=modalidadAplicable(asesor,servicios,value.modalidad);
 const cambiar=(p:Partial<CondicionInicial>)=>onChange({...value,...p});
 const minutos=aMin(value.salida)-aMin(value.entrada)-Number(value.pausa);
 return <fieldset disabled={busy} className="space-y-4 rounded-xl border border-brand-100 bg-brand-50/40 p-4">
  <div className="flex items-start gap-3"><Wallet className="mt-0.5 h-5 w-5 text-brand-700"/><div><h3 className="font-semibold text-brand-900">Remuneración y jornada inicial</h3><p className="text-xs text-brand-600">La información se registra junto al contrato y se reutiliza en la gestión laboral.</p></div></div>
  {asesor&&<div><FieldLabel htmlFor="modalidad-remuneracion">Modalidad de remuneración *</FieldLabel><Select id="modalidad-remuneracion" value={value.modalidad} onChange={e=>cambiar({modalidad:e.target.value as ModalidadRemuneracion|'',monto:''})}><option value="">Selecciona una modalidad</option>{!servicios&&<option value="SUELDO_FIJO">Sueldo fijo · asistencia y bonos</option>}{servicios&&<option value="SOLO_COMISION">Solo comisión · sin jornada obligatoria</option>}{servicios&&<option value="HONORARIOS_FIJOS">Honorarios fijos · sin jornada obligatoria</option>}</Select></div>}
  {modalidad&&modalidad!=='SOLO_COMISION'&&<div><FieldLabel htmlFor="remuneracion-inicial">{servicios?'Honorarios mensuales':practicas?'Subvención mensual':'Sueldo mensual bruto'} (S/) *</FieldLabel><Input id="remuneracion-inicial" inputMode="decimal" value={value.monto} onChange={e=>cambiar({monto:e.target.value})} placeholder="0.00"/></div>}
  {modalidad==='SOLO_COMISION'&&<div className="flex gap-2 rounded-lg border border-blue-100 bg-blue-50 p-3 text-xs text-blue-900"><Info className="h-4 w-4 shrink-0"/>Se aplicará la política general de comisiones vigente. No genera sueldo ni obligación de marcar asistencia.</div>}
  {modalidad==='SUELDO_FIJO'&&<div className="space-y-3 rounded-lg border border-brand-100 bg-white p-3"><h4 className="flex items-center gap-2 text-sm font-semibold"><Clock className="h-4 w-4"/>Horario semanal</h4>
   <div className="grid gap-3 sm:grid-cols-3"><label className="text-xs font-medium">Entrada<Input className="mt-1" type="time" value={value.entrada} onChange={e=>cambiar({entrada:e.target.value})}/></label><label className="text-xs font-medium">Salida<Input className="mt-1" type="time" value={value.salida} onChange={e=>cambiar({salida:e.target.value})}/></label><label className="text-xs font-medium">Descanso (min)<Input className="mt-1" type="number" min="0" max="719" value={value.pausa} onChange={e=>cambiar({pausa:e.target.value})}/></label></div>
   <div className="flex flex-wrap gap-2">{['Lun','Mar','Mié','Jue','Vie','Sáb','Dom'].map((d,i)=><button key={d} type="button" aria-pressed={value.dias[i]} className={'rounded-lg border px-3 py-2 text-xs font-medium '+(value.dias[i]?'border-brand-800 bg-brand-800 text-white':'border-brand-200 bg-white text-brand-600')} onClick={()=>cambiar({dias:value.dias.map((v,j)=>j===i?!v:v)})}>{d}</button>)}</div>
   <p className="text-xs text-brand-600">{minutos>0&&value.entrada&&value.salida?Math.floor(minutos*value.dias.filter(Boolean).length/60)+' h '+(minutos*value.dias.filter(Boolean).length%60)+' min semanales':'Selecciona horas y días de trabajo.'}</p>
   <label className="block text-xs font-medium">Divisor de remuneración<Input className="mt-1" type="number" min="1" max="31" value={value.divisor} onChange={e=>cambiar({divisor:e.target.value})}/><span className="mt-1 block text-brand-500">Verifica el divisor que corresponde a la política laboral; no se aplica ningún descuento automático.</span></label>
  </div>}
  {modalidad==='SUELDO_FIJO'&&asesor&&<p className="text-xs text-brand-600">Las ventas cuentan para el rendimiento comercial, pero no generan nuevas comisiones.</p>}
 </fieldset>;
}
