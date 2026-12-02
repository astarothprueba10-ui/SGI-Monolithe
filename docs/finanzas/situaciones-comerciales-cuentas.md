# Estados comerciales y cuentas receptoras
- La etapa persistida del CRM no cambia: un cliente convertido conserva su condición. Se calculan por separado las separaciones pendientes y vigentes, las ventas pendientes de Finanzas y las ventas pendientes de contrato. Se excluyen separaciones ya vinculadas a una venta no anulada.
- Migración 189 agrega una consulta de solo lectura restringida a la cartera autorizada. No crea estados que rompan transiciones existentes.
- El formulario permite banco BCP, Interbank, BBVA, Banco de la Nación u otro; Yape/Plin usa una billetera compartida en PEN con celular de 9 dígitos. Caja se conserva para efectivo.
- No se registran cuentas ficticias como cuentas reales ni se retira el requisito de conciliación real de una base compartida. Para ensayar cobros con datos sintéticos se debe utilizar una base de pruebas aislada, sin publicación de instrucciones de pago al cliente. Los datos de prueba no deben migrarse al ambiente final.
- Pendiente: ejecutar migración, compilar y validar en entorno local; preparar cuentas de ensayo en una base aislada.
