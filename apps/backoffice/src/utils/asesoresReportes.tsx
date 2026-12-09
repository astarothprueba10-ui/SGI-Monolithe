import ExcelJS from 'exceljs';
import {Document,Page,Text,View,StyleSheet,pdf} from '@react-pdf/renderer';

export type Registro={id:number;idAsesor?:number;[key:string]:unknown};
export type Persona={id:number;codigo:string;nombre:string;tipo:string;estado:string;operativo:boolean};
export type Reporte={desde:string;hasta:string;corte:string;laboral:boolean;comercial:boolean;financiero:boolean;asesores:Persona[];ventas:Registro[];comisiones:Registro[];condiciones:Registro[];externas:Registro[];asistencias:Registro[];incidenciasLaborales?:Registro[];bonos:Registro[];liquidaciones:Registro[];recuperaciones:Registro[];pagos:Registro[]};
export type Seccion={key:'ventas'|'comisiones'|'condiciones'|'externas'|'asistencias'|'incidenciasLaborales'|'bonos'|'liquidaciones'|'recuperaciones'|'pagos';titulo:string;columnas:[string,string][]};
export const secciones:Seccion[]=[
 {key:'ventas',titulo:'Ventas',columnas:[['codigo','Venta'],['fecha','Fecha venta'],['firma','Firma contrato'],['estado','Estado venta'],['elegible','Elegible al corte'],['moneda','Moneda'],['precio','Precio final'],['participacion','Participación (%)'],['atribuido','Importe atribuido']]},
 {key:'comisiones',titulo:'Comisiones',columnas:[['codigo','Comisión'],['venta','Venta'],['fecha','Generación'],['pagado','Fecha pago'],['situacion','Situación al corte'],['moneda','Moneda'],['monto','Importe'],['idLiquidacion','Liquidación']]},
 {key:'condiciones',titulo:'Condiciones laborales',columnas:[['desde','Vigente desde'],['esquema','Esquema'],['horario','Horario'],['moneda','Moneda'],['sueldo','Sueldo mensual'],['contado','Tasa contado (%)'],['financiada','Tasa financiada (%)'],['responsable','Responsable']]},
 {key:'externas',titulo:'Condiciones externas',columnas:[['desde','Vigente desde'],['contado','Tasa contado (%)'],['financiada','Tasa financiada (%)'],['responsable','Responsable']]},
 {key:'asistencias',titulo:'Asistencia',columnas:[['fecha','Fecha'],['estado','Estado'],['minutos','Minutos previstos'],['moneda','Moneda'],['descuento','Descuento propuesto'],['responsable','Responsable']]},
 {key:'incidenciasLaborales',titulo:'Incidencias laborales',columnas:[['fecha','Fecha'],['estado','Estado'],['tipo','Solicitud'],['alertas','Alertas'],['tardanza','Retraso (min)'],['anticipada','Salida anticipada (min)'],['adicional','Permanencia adicional (min)'],['decision','Decisión']]},
 {key:'bonos',titulo:'Bonos',columnas:[['periodo','Quincena'],['nombre','Bono'],['tipo','Tipo'],['estado','Estado al corte'],['moneda','Moneda'],['monto','Importe'],['meta','Meta'],['avance','Avance'],['responsable','Responsable']]},
 {key:'liquidaciones',titulo:'Liquidaciones',columnas:[['id','Liquidación'],['periodo','Desde'],['hasta','Hasta'],['estado','Estado al corte'],['moneda','Moneda'],['sueldo','Sueldo'],['comisiones','Comisiones'],['bonos','Bonos'],['descuentos','Descuentos'],['total','Neto interno'],['revisado','Revisó'],['aprobado','Aprobó']]},
 {key:'recuperaciones',titulo:'Recuperaciones',columnas:[['comision','Comisión'],['fecha','Fecha apertura'],['estado','Estado'],['moneda','Moneda'],['autorizado','Autorizado'],['cobrado','Cobrado al corte'],['pendiente','Por confirmar'],['saldo','Saldo al corte']]},
 {key:'pagos',titulo:'Operaciones financieras',columnas:[['id','Operación'],['tipo','Tipo'],['origen','Origen'],['fecha','Fecha bancaria'],['estado','Estado'],['moneda','Moneda'],['monto','Importe'],['referencia','Referencia'],['responsable','Registró'],['confirmado','Resolvió']]}
];
export const permitidas=(r:Reporte)=>secciones.filter(s=>s.key==='ventas'||s.key==='comisiones'||(s.key==='externas'||s.key==='recuperaciones'?r.comercial:s.key==='pagos'?r.laboral&&r.financiero:r.laboral));
export const nombre=(r:Reporte,id:unknown)=>r.asesores.find(a=>a.id===Number(id))?.nombre??'Asesor no identificado';
const montos=new Set(['precio','atribuido','monto','sueldo','descuento','comisiones','bonos','descuentos','total','autorizado','cobrado','pendiente','saldo']);
export const moneda=(n:unknown,c:unknown)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:String(c||'PEN')}).format(Number(n)||0);
const etiquetas:Record<string,string>={PENDIENTE:'Pendiente',APROBADA:'Aprobada',PAGADA:'Pagada',ANULADA:'Anulada',BLOQUEADA:'Bloqueada',RESERVADA:'Reservada',REVISADA:'Revisada',OBSERVADA:'Observada',LIQUIDADA_SIN_PAGO:'Cerrada sin pago',CONFIRMADO:'Confirmado',RECHAZADO:'Rechazado',FALTA_PENDIENTE:'Falta por evaluar',JUSTIFICADA:'Justificada',INJUSTIFICADA:'No justificada',PRESENTE:'Presente',EXCLUIDA:'Excluida',RECUPERACION_AUTORIZADA:'Recuperación autorizada',PENDIENTE_EVALUACION:'Por evaluar',REQUIERE_CONCILIACION:'Requiere conciliación',SIN_RECUPERACION:'Sin recuperación',CUMPLE:'Cumple',META_PENDIENTE:'Meta pendiente',ANULADO:'Anulado'};
export const mostrar=(k:string,v:unknown,row:Registro):string=>v===null||v===undefined?'—':typeof v==='boolean'?(v?'Sí':'No'):montos.has(k)?moneda(v,row.moneda):etiquetas[String(v)]??String(v);
export function descargar(blob:Blob,archivo:string){const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download=archivo;document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);}
const safe=(v:unknown):string|number=>typeof v==='number'&&Number.isFinite(v)?v:typeof v==='boolean'?(v?'Sí':'No'):(/^[\s]*[=+\-@\t\r]/.test(String(v??''))?"'":'')+String(v??'');
export async function exportarAsesores(r:Reporte,asesor:string){
 const wb=new ExcelJS.Workbook();wb.creator='MONOLITHE';const ws=wb.addWorksheet('Resumen');
 ws.columns=[{width:35},{width:70}];ws.addRows([['MONOLITHE | Asesores y comisiones'],['Periodo',r.desde+' al '+r.hasta],['Corte de estados',r.corte],['Alcance',asesor==='TODOS'?'Todos los asesores':nombre(r,asesor)],['Ventas','Fecha venta o firma dentro del rango; elegibilidad actual.'],['Comisiones','Generadas o pagadas en el rango; estado actual.'],['Liquidaciones','Quincenas que intersectan el rango; estado actual.'],['Recuperaciones','Apertura en el periodo o saldo vigente; cobros acumulados al corte.'],['Monedas','No sumar importes de monedas diferentes.'],['Aviso','Reporte interno; no constituye planilla legal ni comprobante bancario.']]);ws.getRow(1).font={bold:true,size:16,color:{argb:'FF152B45'}};
 const ficha=wb.addWorksheet('Asesores');ficha.addRow(['Código','Asesor','Tipo','Estado','Operativo al corte']);for(const a of r.asesores.filter(a=>asesor==='TODOS'||String(a.id)===asesor))ficha.addRow([safe(a.codigo),safe(a.nombre),safe(a.tipo),safe(a.estado),a.operativo?'Sí':'No']);
 for(const s of permitidas(r)){
  const hoja=wb.addWorksheet(s.titulo);hoja.addRow(['Asesor',...s.columnas.map(c=>c[1])]);for(const row of (r[s.key]??[]))hoja.addRow([safe(nombre(r,row.idAsesor)),...s.columnas.map(([k])=>safe(row[k]))]);
  s.columnas.forEach(([k],i)=>{if(montos.has(k))hoja.getColumn(i+2).numFmt='#,##0.00;[Red](#,##0.00)';});
 }
 if(r.laboral){const hoja=wb.addWorksheet('Detalle liquidaciones');hoja.addRow(['Liquidación','Asesor','Moneda','Tipo','Origen','Importe']);for(const l of r.liquidaciones){const items=Array.isArray(l.items)?l.items:[];for(const i of items)hoja.addRow([l.id,safe(nombre(r,l.idAsesor)),safe(l.moneda),safe(i.tipo),safe(i.origen),safe(i.importe)]);}hoja.getColumn(6).numFmt='#,##0.00;[Red](#,##0.00)';}
 for(const hoja of wb.worksheets.filter(h=>h!==ws)){hoja.views=[{state:'frozen',ySplit:1}];hoja.autoFilter={from:{row:1,column:1},to:{row:1,column:hoja.columnCount}};hoja.getRow(1).eachCell(cell=>{cell.font={bold:true,color:{argb:'FFFFFFFF'}};cell.fill={type:'pattern',pattern:'solid',fgColor:{argb:'FF152B45'}};});hoja.columns.forEach(c=>{let len=12;c.eachCell?.(cell=>{len=Math.max(len,String(cell.value??'').length+2);});c.width=Math.min(48,len);});}
 const buffer=await wb.xlsx.writeBuffer();descargar(new Blob([buffer],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}),'Monolithe-Asesores-'+(asesor==='TODOS'?'General':asesor)+'-'+r.desde+'-'+r.hasta+'.xlsx');
}
const st=StyleSheet.create({page:{padding:36,fontSize:10,fontFamily:'Helvetica',color:'#152B45'},header:{backgroundColor:'#152B45',padding:18,marginBottom:18},marca:{color:'#D9B168',fontSize:10,marginBottom:7},titulo:{color:'#FFFFFF',fontSize:19,fontWeight:700},sub:{color:'#D7E2EF',marginTop:5,fontSize:10},line:{flexDirection:'row',justifyContent:'space-between',borderBottomWidth:.6,borderBottomColor:'#DDE7F0',paddingVertical:8},total:{fontSize:15,fontWeight:700,color:'#047857',marginTop:10},section:{fontWeight:700,fontSize:12,marginTop:18,marginBottom:6},note:{fontSize:9,lineHeight:1.5,marginTop:12},foot:{position:'absolute',bottom:18,left:36,right:36,fontSize:8,color:'#64748B'}});
export async function exportarLiquidacionPdf(r:Reporte,l:Registro){
 if(!r.laboral)throw new Error('No dispone de permiso para liquidaciones.');
 const pago=l.pago as Record<string,unknown>|null|undefined;
 const items=Array.isArray(l.items)?l.items:[];const pagada=l.estado==='PAGADA'&&!!pago;
 const documento=<Document title={'Liquidación interna LIQ-'+l.id} author="MONOLITHE"><Page size="A4" style={st.page}>
 <View style={st.header}><Text style={st.marca}>MONOLITHE | GESTIÓN ECONÓMICA</Text><Text style={st.titulo}>Liquidación interna LIQ-{l.id}</Text><Text style={st.sub}>{nombre(r,l.idAsesor)} · {String(l.periodo)} al {String(l.hasta)}</Text><Text style={st.sub}>Estado: {mostrar('estado',l.estado,l)} · Corte: {r.corte}</Text></View>
 <Text style={st.section}>Resumen económico · {String(l.moneda)}</Text>
 {([['Sueldo','sueldo'],['Comisiones','comisiones'],['Bonificaciones','bonos'],['Descuentos','descuentos']] as const).map(([label,k])=><View key={k} style={st.line}><Text>{label}</Text><Text>{k==='descuentos'?'- ':''}{moneda(l[k],l.moneda)}</Text></View>)}
 <Text style={st.total}>Neto interno: {moneda(l.total,l.moneda)}</Text>
 <Text style={st.section}>Detalle de conceptos</Text>
 {items.map((i,index)=><View key={index} style={st.line} wrap={false}><Text>{String(i.tipo)} · Ref. {String(i.detalle?.codigo??i.detalle?.nombre??i.detalle?.fecha??i.origen)}</Text><Text>{moneda(i.importe,l.moneda)}</Text></View>)}
 <Text style={st.section}>Responsables</Text><Text>Revisión: {String(l.revisado??'No registrado')}</Text><Text>Aprobación: {String(l.aprobado??'Pendiente')}</Text>
 {pagada&&pago?<><Text style={st.section}>Desembolso confirmado</Text><Text>{String(pago.codigo)} · {String(pago.fecha)} · {String(pago.confirmado??'')}</Text>{pago.referencia!=null&&<Text>Referencia: {String(pago.referencia)}</Text>}</>:<Text style={st.note}>No acredita un desembolso confirmado. Consulte el estado en Finanzas.</Text>}
 <Text style={st.note}>Documento interno de gestión económica, no constituye boleta de pago laboral, planilla legal, firma digital ni comprobante bancario. No sustituye el voucher de la transferencia.</Text>
 <Text fixed style={st.foot} render={({pageNumber,totalPages})=>'SIGI MONOLITHE · LIQ-'+l.id+' · '+pageNumber+'/'+totalPages}/>
 </Page></Document>;
 descargar(await pdf(documento).toBlob(),'Monolithe-LIQ-'+l.id+'.pdf');
}
