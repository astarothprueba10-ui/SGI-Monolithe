# Flujo venta: validación financiera previa (Sprint actual)

- Solicitud: conserva venta PENDIENTE, lote RESERVADO, contrato técnico PENDIENTE_FIRMA y plan PENDIENTE sin cuotas exigibles. El cliente comercial sigue siendo potencial; la ficha técnica crm_clientes es necesaria por las FK actuales.
- Finanzas: revisión de comprobante y conciliación real en una transacción. El abono de inicial se aplica al plan pendiente sin activarlo. Para varios comprobantes, deben cubrir exactamente el total. La separación acreditada debe estar conciliada en una cuenta real.
- Contrato: solo permite carga, registro y aprobación si la suma de los pagos aprobados y conciliados cubre el importe exigido, incluidas las separaciones acreditadas. La firma aprobada convierte el prospecto, vende el lote y activa el plan existente.
- Histórico: no se cambian ventas contratadas, contratos firmados, pagos, ni archivos. Se mantienen los procedimientos de cobro histórico. Las ventas pendientes anteriores quedan sujetas al control previo.
- Pendiente de pruebas de integración en una base aislada: venta directa, separación agrupada, crédito total, inicial, múltiples documentos, efectivo, observación y subsanación comercial, reintento, concurrencia, anulación, autorización y cargas. No aplicar la migración sin completar la validación.
- La migración 188 implementa subsanación comercial del soporte observado, archivo previo conservado, referencia corregible y separación de iniciales históricas mediante marcador de cohorte. Sigue pendiente la revisión transversal de vistas comerciales y portal. No eliminar datos ni flujos de recuperación históricos.

Se bloquea la cancelación automática de solicitudes con pagos de venta o separación confirmados, manteniendo el lote reservado. Se habilita la selección de hasta ocho comprobantes en la venta individual. El registro multílote conserva de momento un comprobante por cada lote para evitar reutilizar transferencias.

188: la subsanación conserva el monto y método pactados; permite corregir un soporte o agregar el faltante ante observación. No permite modificar una venta conciliada. Las ventas antiguas sin registro de medio de pago requieren regularización explícita; no se inventan importes. Pruebas de integración y compilación local todavía pendientes.
