# Finanzas — reorganización y confirmación automática
- Cuatro pestañas principales: Historial, Separaciones, Ventas, Cuotas.
- Cuentas receptoras en Financiamiento y pagos, conservando permisos vigentes.
- Incidencias generales y recuperación histórica/reversión disponibles bajo Historial, no como tarea ordinaria.
- Separaciones: la nueva confirmación con cuenta real combina revisión y conciliación; se preserva el flujo de conciliación de cobros históricos. Ventas: conserva revisión documental y conciliación por comprobante; la conciliación de inicial de venta ya aplica su importe.
- Cuotas e iniciales adicionales: elegir cuenta real compatible y confirmar el ingreso; una función transaccional reutiliza revisión, aplicación y auditoría existentes, crea movimiento por la categoría correspondiente y rechaza inconsistencias. La aplicación no se repite al reintentar.
- No se migran ni se aplican automáticamente cobros anteriores. Los excedentes, distribución entre múltiples cuotas, cobros sin destino y reversiones contables completas necesitan políticas explícitas y pruebas separadas. El flujo anterior de revisión sin cuenta permanece por compatibilidad con clientes antiguos; el nuevo backoffice usa confirmación con cuenta.
- Antes de aprobar: aplicar migraciones 180, 181 y 182 autorizadas, ejecutar pruebas locales y verificar roles, cuentas reales, pagos exactos/parciales, reintento, error de cuenta, rechazo, concurrencia y actualización del portal. No probar con dinero real.

Las incidencias de cada concepto se filtran antes de paginar; la vista general conserva los hallazgos históricos y recuperaciones. La configuración admite bancos, cajas y billeteras reales, con alta auditada y autorización de Gerencia. La migración no crea cuentas.

## Alcance del sprint revisado
Se retiran las pantallas de incidencias y recuperación/reversión de la navegación; los procedimientos y registros históricos se conservan para un sprint posterior. Ventas: Ver, Aprobar, Observar (sin adjuntar comprobante de pago); la conciliación aprobada sigue accesible dentro de Ver. Los comprobantes múltiples se gestionan individualmente. Observación exige motivo de 10 a 500 caracteres y evidencia opcional privada de hasta 5 MB, que no constituye comprobante ni afecta saldos. Una venta histórica sin comprobante se puede observar pero no aprobar. Migración 183 pendiente de autorización.

La bandeja conserva la última observación de ventas sin comprobante. La consulta de observaciones y sus anexos usa permisos financieros. La limpieza de cargas abandonadas se difiere; no se eliminan evidencias ni datos existentes.
