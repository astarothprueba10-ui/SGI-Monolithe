// Declaración documental previa a la confirmación financiera. No acredita un ingreso.
type ConceptoEfectivo='SEPARACION'|'INICIAL'|'CONTADO'|'CUOTAS';
type DetalleCuota={numero:number;centavos:number};
type DatosEfectivo={
 concepto:ConceptoEfectivo; cliente:string; proyecto:string; lotes:string[];
 centavos:number; moneda?:string; codigoOperacion?:string; codigoProspecto?:string;
 documento?:string; cuenta?:string; fechaOperacion?:string; cuotas?:DetalleCuota[];
};
const conceptos:Record<ConceptoEfectivo,{titulo:string;codigo:string}>={
 SEPARACION:{titulo:'Separación de lote',codigo:'SEP'},
 INICIAL:{titulo:'Inicial de venta',codigo:'INI'},
 CONTADO:{titulo:'Venta al contado',codigo:'CON'},
 CUOTAS:{titulo:'Pago de cuotas',codigo:'CUO'}
};
// El prefijo de carga es requerido por los procedimientos financieros actuales.
// Nunca se muestra el nombre técnico al usuario como título del comprobante.
export function nombreVisibleComprobante(nombre:string,concepto?:string):string{
 if(!/^DECLARACION-EFECTIVO-PENDIENTE-.*\.pdf$/i.test(nombre))return nombre;
 const etiqueta=concepto? ' · '+concepto:'';
 return 'Declaración de efectivo'+etiqueta+'.pdf';
}

export async function crearConstanciaEfectivo(datos:DatosEfectivo):Promise<File>{
 if(!Number.isSafeInteger(datos.centavos)||datos.centavos<=0||!datos.cliente.trim()||!datos.proyecto.trim()||!datos.lotes.length||datos.lotes.some(l=>!l.trim()))throw new Error('Datos comerciales de efectivo incompletos.');
 if(datos.concepto==='CUOTAS'&&(!datos.cuotas?.length||datos.cuotas.some(c=>!Number.isSafeInteger(c.centavos)||c.centavos<=0)||datos.cuotas.reduce((n,c)=>n+c.centavos,0)!==datos.centavos))throw new Error('Detalle de cuotas inconsistente.');
 const {Document,Page,Text,View,StyleSheet,pdf}=await import('@react-pdf/renderer');
 const tipo=conceptos[datos.concepto];
 const ahora=new Date();
 const fecha=new Intl.DateTimeFormat('es-PE',{dateStyle:'medium',timeStyle:'short',timeZone:'America/Lima'}).format(ahora);
 const anio=new Intl.DateTimeFormat('en',{year:'numeric',timeZone:'America/Lima'}).format(ahora);
 // Referencia documental, no código de pago: el pago aún no existe al generar el PDF.
 const referencia='EFE-'+tipo.codigo+'-'+anio+'-'+crypto.randomUUID().replace(/-/g,'').slice(0,12).toUpperCase();
 const moneda=datos.moneda??'PEN';
 const dinero=(c:number)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda,minimumFractionDigits:2,maximumFractionDigits:2}).format(c/100);
 const fechaOperacion=datos.fechaOperacion?.split('-').reverse().join('/');
 const S=StyleSheet.create({
  page:{padding:36,paddingBottom:60,fontFamily:'Helvetica',fontSize:10,color:'#0E1F33',backgroundColor:'#FFFFFF'},
  header:{backgroundColor:'#0E1F33',padding:20,borderRadius:6},
  brand:{fontSize:12,fontFamily:'Helvetica-Bold',letterSpacing:1.4,color:'#E0C68C'},
  heading:{fontSize:23,fontFamily:'Helvetica-Bold',color:'#FFFFFF',marginTop:9},
  subtitle:{fontSize:10,color:'#C7D8E8',marginTop:6},
  accent:{height:3,backgroundColor:'#C39A47',marginBottom:16},
  status:{padding:12,backgroundColor:'#F7EFDD',borderRadius:5,marginBottom:15},
  statusTitle:{fontSize:10,fontFamily:'Helvetica-Bold',color:'#785B21'},
  statusText:{fontSize:9,color:'#785B21',marginTop:5,lineHeight:1.4},
  summary:{flexDirection:'row',alignItems:'center',backgroundColor:'#F4F7FA',padding:15,borderRadius:5,marginBottom:16},
  amount:{fontSize:24,fontFamily:'Helvetica-Bold',marginTop:5},
  label:{fontSize:9,color:'#3B628F',marginBottom:4},
  value:{fontSize:11,fontFamily:'Helvetica-Bold',lineHeight:1.3},
  section:{fontSize:12,fontFamily:'Helvetica-Bold',color:'#1E3A5C',marginTop:4,marginBottom:10},
  line:{flexDirection:'row',borderBottomWidth:1,borderBottomColor:'#E5EDF5',paddingVertical:9},
  cell:{flex:1,paddingRight:12},
  tableHead:{flexDirection:'row',backgroundColor:'#1E3A5C',color:'#FFFFFF',padding:10,fontFamily:'Helvetica-Bold',fontSize:10},
  tableRow:{flexDirection:'row',padding:10,borderBottomWidth:1,borderBottomColor:'#E5EDF5'},
  total:{flexDirection:'row',justifyContent:'space-between',padding:11,backgroundColor:'#F4F7FA',fontFamily:'Helvetica-Bold'},
  note:{marginTop:17,padding:12,borderLeftWidth:3,borderLeftColor:'#C39A47',backgroundColor:'#F4F7FA',fontSize:9,lineHeight:1.5},
  footer:{position:'absolute',bottom:27,left:36,right:36,borderTopWidth:1,borderTopColor:'#C7D8E8',paddingTop:9,flexDirection:'row',justifyContent:'space-between',color:'#3B628F',fontSize:8}
 });
 const campo=(label:string,value:string)=><View style={S.cell}><Text style={S.label}>{label}</Text><Text style={S.value}>{value}</Text></View>;
 const blob=await pdf(<Document title={'Declaración de efectivo · '+tipo.titulo} author="SIGI Monolithe">
  <Page size="A4" style={S.page}>
   <View style={S.header}><Text style={S.brand}>SIGI  /  MONOLITHE</Text><Text style={S.heading}>Declaración de efectivo</Text><Text style={S.subtitle}>Control interno de ingresos  ·  {tipo.titulo}</Text></View>
   <View style={S.accent}/>
   <View style={S.status} wrap={false}><Text style={S.statusTitle}>PENDIENTE DE VERIFICACIÓN POR FINANZAS</Text><Text style={S.statusText}>No es un comprobante bancario, recibo de caja ni acredita la recepción del dinero.</Text></View>
   <View style={S.summary} wrap={false}><View style={{flex:1}}><Text style={S.label}>IMPORTE DECLARADO</Text><Text style={S.amount}>{dinero(datos.centavos)}</Text></View><View style={{flex:1}}><Text style={S.label}>REFERENCIA DOCUMENTAL</Text><Text style={{...S.value,fontSize:10}}>{referencia}</Text><Text style={{...S.label,marginTop:7}}>Método: Efectivo</Text></View></View>
   <Text style={S.section}>01  /  Datos comerciales</Text>
   <View style={S.line} wrap={false}>{campo('Cliente / prospecto',datos.cliente)}{datos.documento?campo('Documento',datos.documento):datos.codigoProspecto?campo('Código de prospecto',datos.codigoProspecto):campo('Concepto',tipo.titulo)}</View>
   <View style={S.line} wrap={false}>{campo('Proyecto',datos.proyecto)}{campo(datos.lotes.length>1?'Lotes':'Lote',datos.lotes.join(', '))}</View>
   {(datos.codigoOperacion||datos.codigoProspecto&&datos.documento)&&<View style={S.line} wrap={false}>{datos.codigoOperacion&&campo('Código de venta',datos.codigoOperacion)}{datos.codigoProspecto&&datos.documento&&campo('Código de prospecto',datos.codigoProspecto)}</View>}
   <View style={{...S.line,marginBottom:15}} wrap={false}>{campo('Fecha de declaración (Lima)',fecha)}{campo(fechaOperacion?'Fecha de operación declarada':'Cuenta receptora',fechaOperacion??datos.cuenta??'Por verificar en Finanzas')}</View>
   {fechaOperacion&&datos.cuenta&&<View style={{...S.line,marginBottom:12}} wrap={false}>{campo('Caja declarada',datos.cuenta)}</View>}
   <Text style={S.section}>02  /  Detalle del abono declarado</Text>
   <View style={S.tableHead}><Text style={{flex:1}}>Concepto</Text><Text style={{width:125,textAlign:'right'}}>Importe</Text></View>
   {datos.cuotas?.length?datos.cuotas.map(c=><View key={c.numero} style={S.tableRow} wrap={false}><Text style={{flex:1}}>Cuota {String(c.numero).padStart(2,'0')}</Text><Text style={{width:125,textAlign:'right'}}>{dinero(c.centavos)}</Text></View>):<View style={S.tableRow} wrap={false}><Text style={{flex:1}}>{tipo.titulo}</Text><Text style={{width:125,textAlign:'right'}}>{dinero(datos.centavos)}</Text></View>}
   <View style={S.total} wrap={false}><Text>Total declarado</Text><Text>{dinero(datos.centavos)}</Text></View>
   <View style={S.note} wrap={false}><Text>Documento de uso interno. El área de Finanzas debe verificar el ingreso real en caja antes de confirmar el cobro y aplicarlo en el sistema.</Text></View>
   <View style={S.footer} fixed><Text>SIGI MONOLITHE  |  Control financiero interno</Text><Text render={({pageNumber,totalPages})=>'Página '+pageNumber+' de '+totalPages}/></View>
  </Page>
 </Document>).toBlob();
 return new File([blob],'DECLARACION-EFECTIVO-PENDIENTE-'+referencia+'.pdf',{type:'application/pdf'});
}

export async function crearConstanciaEfectivoCuotas(datos:{venta:string;cliente:string;proyecto:string;lote:string;cuotas:DetalleCuota[];centavos:number;moneda:string;cuenta:string;fechaOperacion:string;concepto?:'INICIAL'|'CUOTAS'}):Promise<File>{
 return crearConstanciaEfectivo({concepto:datos.concepto??'CUOTAS',cliente:datos.cliente,proyecto:datos.proyecto,lotes:[datos.lote],codigoOperacion:datos.venta,cuotas:datos.cuotas,centavos:datos.centavos,moneda:datos.moneda,cuenta:datos.cuenta,fechaOperacion:datos.fechaOperacion});
}
