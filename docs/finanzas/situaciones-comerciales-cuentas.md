# Estados comerciales y cuentas receptoras
- La etapa persistida del CRM no cambia: un cliente convertido conserva su condición. Se calculan por separado las separaciones pendientes y vigentes, las ventas pendientes de Finanzas y las ventas pendientes de contrato. Se excluyen separaciones ya vinculadas a una venta no anulada.
- Migración 189 agrega una consulta de solo lectura restringida a la cartera autorizada. No crea estados que rompan transiciones existentes.
- El formulario permite banco BCP, Interbank, BBVA, Banco de la Nación u otro; Yape/Plin usa una billetera compartida en PEN con celular de 9 dígitos. Caja se conserva para efectivo.
- No se registran cuentas ficticias como cuentas reales ni se retira el requisito de conciliación real de una base compartida. Para ensayar cobros con datos sintéticos se debe utilizar una base de pruebas aislada, sin publicación de instrucciones de pago al cliente. Los datos de prueba no deben migrarse al ambiente final.
- Pendiente: ejecutar migración, compilar y validar en entorno local; preparar cuentas de ensayo en una base aislada.

Se prepara `database/seeds/189_cuentas_receptoras_ensayo.sql` con cinco cuentas sintéticas, nombres comerciales normales y marca interna FIXTURE. La ejecución requiere base local aislada `sgi_monolithe_test` y activación explícita de sesión. No ejecutar en la base compartida. La migración 189 también valida Yape/Plin (PEN, celular peruano de nueve dígitos y proveedor conjunto) en servidor. No se efectuará ninguna transferencia con los identificadores de ensayo.

Ajuste UI: resumen compacto de operaciones en CRM con detalle completo accesible; selector de tipo de cuenta mediante tres opciones visibles, campos condicionales y restablecimiento al cambiar el tipo. La semilla de cinco cuentas sigue reservada a la base aislada; este ajuste no requiere migración ni crea cuentas en Supabase.
