# Anulaciones: alcance y reglas de la primera entrega

## Activación
Migraciones 199, 200 y 201, en orden. Requieren aprobación y pruebas en una base aislada antes de aplicar a una base compartida. No ejecutar la tarea de mora manualmente contra producción para probar.

## Reglas
- Separaciones: se mantiene la caducidad por fecha de vencimiento y registro de historial que ya ejecuta el cron existente. Los pagos y vouchers se conservan.
- Ventas: el plan ACTIVO y vigente, las aplicaciones confirmadas y la fecha de Lima determinan la mora. Tres números de cuota consecutivos con saldo vencido abren un expediente automático. Una cuota pagada rompe el tramo; una cuota parcialmente pagada conserva saldo y cuenta como vencida. No se cuentan cuotas futuras.
- La tarea propuesta se ejecuta cada 15 minutos; no reabre una solicitud activa ni el mismo inicio de tramo previamente evaluado.
- La detección no equivale a resolución contractual, no dispone de dinero y no libera lotes.
- Solicitudes manuales: permisos, motivos, versión, dictamen independiente según corresponda, aprobación de Gerencia. Ejecución disponible únicamente en casos simples sin historial de dinero, comprobantes, financiación ni contrato que requiera resolución.
- Finanzas puede proponer devolución y retención con importes explícitos y sustento; la suma debe coincidir con lo recibido y conciliado. No hay porcentajes predeterminados. La propuesta no acredita un egreso.
- Los roles FINANZAS y ASESORIA_LEGAL ya existen. Asignar usuarios independientes reales mediante gestión de usuarios; no conceder permisos automáticamente a Gerencia ni a asesores.

## Pendiente antes de habilitar anulaciones con dinero o contratos
1. Acordar política contractual de devolución/retención, documentos y responsables.
2. Implementar autorización y prueba privada del egreso, conciliación del reembolso, retenciones documentadas, y cierre de planes/contratos, incluida la distribución de abonos agrupados.
3. Integrar el bloqueo/revisión de nuevos cobros en expedientes aprobados y la cancelación directa antigua con el flujo central.
4. Pruebas transaccionales en base aislada: concurrencia, roles, idempotencia, datos antiguos, reversión y efectos sobre portal y cartera.
5. Compilar Java y TypeScript y verificar interfaz en navegador.

No debe considerarse terminada la anulación automática de ventas con dinero o contrato; el detector inicia el proceso, no lo ejecuta.