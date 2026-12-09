import {useEffect,useState} from 'react';
import {Receipt,RefreshCw,FileSpreadsheet} from 'lucide-react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
type Grupo={moneda:string;casos:number;abonado:number;comisionRetenida:number;administrativosRetenidos:number;retencionTotal:number;devolucion:number};
export function RetencionesAnulacionesFinanzas({desde,hasta,revision}:{desde:string;hasta:string;revision:number}){
 const [items,setItems]=useState<Grupo[]|null>(null),[error,setError]=useState(''),[rev,setRev]=useState(0),[exportando,setExportando]=useState(false);
 useEffect(()=>{const a=new AbortController();setItems(null);setError('');void coreApi.get<{items:Grupo[]}>('/crm/anulaciones/politica-retenciones/resumen-finanzas?desde='+encodeURIComponent(desde)+'&hasta='+encodeURIComponent(hasta),{signal:a.signal,cache:'no-store'}).then(r=>{if(!a.signal.aborted)setItems(r.items);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No fue posible consultar el desglose.');});return()=>a.abort();},[desde,hasta,revision,rev]);
 async function exportar(){
 if(!items?.length||exportando)return;setExportando(true);setError('');
 try{
  const {default:ExcelJS}=await import('exceljs');const wb=new ExcelJS.Workbook();wb.creator='MONOLITHE';
  const resumen=wb.addWorksheet('Periodo');resumen.columns=[{width:30},{width:85}];resumen.addRows([['MONOLITHE','Retenciones por anulaciones contractuales'],['Desde',desde],['Hasta',hasta],['Criterio','Expedientes cerrados, devolución acreditada o cero. Importes separados por moneda.'],['Advertencia','Desglose informativo; no representa nuevos ingresos de caja.']]);resumen.getRow(1).font={bold:true,size:14};
  const hoja=wb.addWorksheet('Retenciones');hoja.addRow(['Moneda','Expedientes','Abonos liquidados','Retención comisión','Gastos administrativos','Retención total','Devolución acreditada']);
  for(const g of items)hoja.addRow([g.moneda,Number(g.casos),Number(g.abonado),Number(g.comisionRetenida),Number(g.administrativosRetenidos),Number(g.retencionTotal),Number(g.devolucion)]);
  hoja.views=[{state:'frozen',ySplit:1}];hoja.autoFilter={from:{row:1,column:1},to:{row:1,column:7}};hoja.columns.forEach((c,i)=>{c.width=i<2?16:26;if(i>=2)c.numFmt='#,##0.00';});hoja.getRow(1).eachCell(c=>{c.font={bold:true,color:{argb:'FFFFFFFF'}};c.fill={type:'pattern',pattern:'solid',fgColor:{argb:'FF152B45'}};});
  const buffer=await wb.xlsx.writeBuffer();const url=URL.createObjectURL(new Blob([buffer],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}));const a=document.createElement('a');a.href=url;a.download='Retenciones_'+desde+'_'+hasta+'.xlsx';document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
 }catch(e){setError(e instanceof Error?e.message:'No fue posible exportar.');}finally{setExportando(false);}
 }
 const dinero=(n:number,m:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:m}).format(n);
 return <Card className="mb-4 overflow-hidden p-0"><header className="flex flex-wrap items-center justify-between gap-2 border-b-4 border-accent-400 bg-brand-900 p-4 text-white"><div className="flex items-center gap-3"><Receipt className="h-6 w-6 text-accent-300"/><div><h2 className="font-semibold">Retenciones por anulaciones contractuales</h2><p className="text-xs text-brand-200">Expedientes cerrados en el período global · importes por moneda</p></div></div><div className="flex flex-wrap gap-2"><Button size="sm" icon={RefreshCw} disabled={exportando||(items===null&&!error)} onClick={()=>setRev(x=>x+1)}>Actualizar desglose</Button><Button size="sm" icon={FileSpreadsheet} disabled={!items?.length||exportando||!!error} onClick={()=>void exportar()}>{exportando?'Exportando…':'Exportar Excel'}</Button></div></header><div className="space-y-3 p-4">
 <p className="text-xs text-brand-600">Información de liquidación, no nuevos ingresos. La devolución acreditada ya forma parte de los egresos confirmados. La comisión original permanece en los desembolsos de asesores.</p>
 {error?<p role="alert" className="text-sm text-rose-700">{error}</p>:items===null?<p role="status" className="text-sm text-brand-600">Consultando liquidaciones…</p>:!items.length?<p className="rounded-lg border border-brand-100 p-4 text-sm text-brand-600">Sin liquidaciones desglosadas y cerradas en este período.</p>:items.map(g=><div key={g.moneda} className="rounded-xl border border-brand-100 p-3"><p className="mb-3 font-semibold text-brand-900">{g.moneda} · {g.casos} expedientes cerrados</p><div className="grid gap-2 sm:grid-cols-2 xl:grid-cols-5">{[['Abonos liquidados',g.abonado],['Retención por comisión',g.comisionRetenida],['Gastos administrativos',g.administrativosRetenidos],['Retención total',g.retencionTotal],['Devoluciones acreditadas',g.devolucion]].map(([k,v])=><div key={String(k)} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-600">{k}</p><p className="font-semibold text-brand-900">{dinero(Number(v),g.moneda)}</p></div>)}</div></div>)}
 </div></Card>;
}
