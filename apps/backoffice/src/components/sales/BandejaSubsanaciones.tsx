import {useMemo,useState} from 'react';
import type {Sale} from '../../types';
import {useAuth} from '../../contexts/AuthContext';
import {formatSoles} from '../../utils/financeMoney';
import {fechaCalendarioLima} from '../../utils/separacionesFiltros';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {RotateCcwIcon,EyeIcon,RefreshCwIcon} from 'lucide-react';
export function BandejaSubsanaciones({operaciones,cargando,onRecuperar,onActualizar}:{operaciones:Sale[];cargando:boolean;onRecuperar:(s:Sale)=>void;onActualizar:()=>void}){
 const {can}=useAuth();
 const [buscar,setBuscar]=useState(''),[tipo,setTipo]=useState('TODOS'),[proyecto,setProyecto]=useState('TODOS'),[asesor,setAsesor]=useState('TODOS'),[desde,setDesde]=useState(''),[hasta,setHasta]=useState('');
 const pendientes=useMemo(()=>operaciones.filter(s=>['OBSERVADA','REQUIERE_REVISION'].includes(s.status)),[operaciones]);
 const opciones=(campo:'project'|'advisor')=>[...new Set(pendientes.map(s=>s[campo]).filter(Boolean))].sort();
 const visibles=pendientes.filter(s=>(tipo==='TODOS'||s.type===tipo)&&(proyecto==='TODOS'||s.project===proyecto)&&(asesor==='TODOS'||s.advisor===asesor)&&(!desde||fechaCalendarioLima(s.dateIso)>=desde)&&(!hasta||fechaCalendarioLima(s.dateIso)<=hasta)&&[s.code,s.buyer,s.lot,s.project,s.advisor].join(' ').toLowerCase().includes(buscar.trim().toLowerCase()));
 return <Card><CardHeader title="Subsanaciones comerciales" description="Operaciones con observaciones pendientes, dentro de tu alcance autorizado."/>
 <div className="space-y-4 p-4">
 <div className="flex flex-wrap items-center justify-between gap-3"><p className="text-sm font-semibold">{pendientes.length} pendientes · {visibles.length} resultados</p><Button variant="secondary" size="sm" icon={RefreshCwIcon} disabled={cargando} onClick={onActualizar}>Actualizar</Button></div>
 <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
 <Input aria-label="Buscar operación" placeholder="Cliente, código, lote..." value={buscar} onChange={e=>setBuscar(e.target.value)}/>
 <Select aria-label="Tipo de operación" value={tipo} onChange={e=>setTipo(e.target.value)}><option value="TODOS">Todas las operaciones</option><option value="Venta">Venta</option><option value="Separación">Separación</option></Select>
 <Select aria-label="Proyecto" value={proyecto} onChange={e=>setProyecto(e.target.value)}><option value="TODOS">Todos los proyectos</option>{opciones('project').map(x=><option key={x} value={x}>{x}</option>)}</Select>
 <Select aria-label="Asesor" value={asesor} onChange={e=>setAsesor(e.target.value)}><option value="TODOS">Todos los asesores</option>{opciones('advisor').map(x=><option key={x} value={x}>{x}</option>)}</Select>
 <label className="text-xs">Fecha de operación desde<Input type="date" value={desde} onChange={e=>setDesde(e.target.value)}/></label>
 <label className="text-xs">Fecha de operación hasta<Input type="date" value={hasta} onChange={e=>setHasta(e.target.value)}/></label>
 </div>
 {cargando?<p role="status" className="text-sm text-brand-500">Consultando operaciones…</p>:visibles.length===0?<p className="py-6 text-center text-sm text-brand-500">No hay observaciones pendientes para estos filtros.</p>:visibles.map(s=><div key={s.id} className="rounded-xl border border-brand-100 p-4"><div className="flex flex-wrap items-start justify-between gap-2"><div><p className="font-semibold text-brand-900">{s.code} · {s.type}</p><p className="text-sm">{s.buyer}</p><p className="text-xs text-brand-500">{s.project} · {s.lot} · {s.advisor||'Sin asesor'}</p></div><div className="text-right"><span className="rounded-full bg-amber-50 px-2 py-1 text-xs text-amber-800">Observada</span><p className="mt-2 text-sm font-semibold">{formatSoles(s.amount)}</p></div></div><p className="my-3 rounded-lg bg-amber-50 p-3 text-xs text-amber-900">{s.observationReason??'Consulta el detalle del comprobante observado.'}</p><div className="flex justify-end"><Button variant="secondary" size="sm" icon={can('sales.create')?RotateCcwIcon:EyeIcon} onClick={()=>onRecuperar(s)}>{can('sales.create')?'Recuperar '+s.type.toLowerCase():'Consultar'}</Button></div></div>)}
 </div></Card>;
}
