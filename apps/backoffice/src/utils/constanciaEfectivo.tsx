// Registro interno de la declaración, no evidencia bancaria ni recibo de caja confirmado.
export async function crearConstanciaEfectivo(prospecto:number,principal:number,centavos:number,lotes:number[]):Promise<File>{
  if(!Number.isSafeInteger(centavos)||centavos<=0||!Number.isSafeInteger(prospecto)||prospecto<=0||!lotes.includes(principal))throw new Error('Datos de efectivo inválidos.');
  const {Document,Page,Text,View,pdf}=await import('@react-pdf/renderer');
  const referencia=crypto.randomUUID();
  const fecha=new Intl.DateTimeFormat('es-PE',{dateStyle:'medium',timeStyle:'medium',timeZone:'America/Lima'}).format(new Date());
  const blob=await pdf(<Document title="Declaración interna de efectivo - pendiente">
    <Page size="A4" style={{padding:42,fontSize:12,color:'#14283e'}}>
      <Text style={{fontSize:19,marginBottom:16}}>SIGI MONOLITHE</Text>
      <Text style={{fontSize:16,marginBottom:12}}>Declaración interna de abono en efectivo</Text>
      <View style={{backgroundColor:'#f1f5f9',padding:14,marginBottom:16}}>
        <Text>Estado: PENDIENTE DE VERIFICACIÓN POR FINANZAS</Text>
        <Text style={{marginTop:8}}>No es un comprobante bancario, recibo de caja ni acredita la recepción del dinero.</Text>
      </View>
      <Text>Importe declarado: S/ {(centavos/100).toFixed(2)}</Text>
      <Text>Prospecto: {prospecto}</Text>
      <Text>Lote principal: {principal}</Text>
      <Text>Lotes de la operación: {lotes.join(', ')}</Text>
      <Text>Fecha de declaración (Lima): {fecha}</Text>
      <Text>Referencia interna: {referencia}</Text>
      <Text style={{marginTop:20}}>Documento generado al registrar una declaración de efectivo. Finanzas debe verificar el ingreso real en caja antes de acreditar el abono.</Text>
    </Page>
  </Document>).toBlob();
  return new File([blob],`DECLARACION-EFECTIVO-PENDIENTE-${referencia}.pdf`,{type:'application/pdf'});
}

/** Declaración interna de cuotas: no es recibo ni certifica el dinero. */
export async function crearConstanciaEfectivoCuotas(datos:{venta:string;cliente:string;lote:string;cuotas:number[];centavos:number;moneda:string;cuenta:string;fechaOperacion:string;concepto?:'INICIAL'|'CUOTAS'}):Promise<File>{
  if(!Number.isSafeInteger(datos.centavos)||datos.centavos<=0||(!datos.cuotas.length&&datos.concepto!=='INICIAL')||!datos.venta||!datos.cuenta)throw new Error('Datos de efectivo inválidos.');
  const {Document,Page,Text,View,pdf}=await import('@react-pdf/renderer');
  const referencia=crypto.randomUUID();
  const fecha=new Intl.DateTimeFormat('es-PE',{dateStyle:'medium',timeStyle:'medium',timeZone:'America/Lima'}).format(new Date());
  const importe=new Intl.NumberFormat('es-PE',{style:'currency',currency:datos.moneda}).format(datos.centavos/100);
  const blob=await pdf(<Document title="Declaración interna de efectivo - cuotas pendientes">
    <Page size="A4" style={{padding:42,fontSize:12,color:'#14283e'}}>
      <Text style={{fontSize:19,marginBottom:16}}>SIGI MONOLITHE</Text>
      <Text style={{fontSize:16,marginBottom:12}}>Declaración interna de {datos.concepto==='INICIAL'?'inicial':'pago de cuotas'} en efectivo</Text>
      <View style={{backgroundColor:'#f1f5f9',padding:14,marginBottom:16}}>
        <Text>Estado: PENDIENTE DE VERIFICACIÓN POR FINANZAS</Text>
        <Text style={{marginTop:8}}>No es recibo de caja ni acredita la recepción de dinero.</Text>
      </View>
      <Text>Venta: {datos.venta}</Text><Text>Cliente: {datos.cliente}</Text><Text>Lote: {datos.lote}</Text>
      {datos.concepto==='INICIAL'?<Text>Concepto: saldo de inicial de venta</Text>:<Text>Cuotas: {datos.cuotas.join(', ')}</Text>}<Text>Importe declarado: {importe}</Text>
      <Text>Caja declarada: {datos.cuenta}</Text><Text>Fecha de operación declarada: {datos.fechaOperacion}</Text>
      <Text>Fecha de generación (Lima): {fecha}</Text><Text>Referencia interna: {referencia}</Text>
      <Text style={{marginTop:20}}>Finanzas debe comprobar el ingreso efectivo en caja antes de confirmar y aplicar el cobro.</Text>
    </Page>
  </Document>).toBlob();
  return new File([blob],`DECLARACION-EFECTIVO-PENDIENTE-${referencia}.pdf`,{type:'application/pdf'});
}
