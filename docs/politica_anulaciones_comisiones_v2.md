# Política de desistimiento y comisiones — decisiones y plan de integración

Estado: cálculo preparatorio; no habilitado en operaciones. Rama feature/asesores-comisiones-2.

## Reglas acordadas
- Desistimiento del cliente: preservar comisión efectivamente desembolsada y su egreso original; evaluar retención al cliente solo si procedente bajo contrato y revisión legal.
- Comisión aprobada sin pagar: anular al ejecutar la anulación cuando no exista derecho adquirido ni desembolso pendiente/inconsistente. El trigger actual ya contempla el caso sin pago.
- Gastos administrativos: porcentaje sobre el total abonado conciliado. Tasa pendiente de aprobación; no asumir 0 ni otra tasa.
- Límite: retención total como máximo el abono conciliado. No generar saldo de deuda automático al cliente ni al asesor.
- Propuesta técnica pendiente de ratificación: priorizar la comisión dentro del límite y aplicar gastos administrativos sobre el remanente disponible, sin cambiar su base de cálculo.
- Separaciones y otras causales conservan sus reglas propias. No aplicar retroactivamente ni imputar al comprador el incumplimiento de la inmobiliaria.

## Integración pendiente, antes de cualquier activación
1. Definir porcentaje y vigencia contractual (y ratificar prioridad de conceptos). Recuperar fuente de pago real, moneda y lista de comisiones desde desembolso_comision; bloquear desembolsos pendientes/inconsistentes.
2. Versionar política y enlazarla al contrato/expediente con evidencia legal. Agregar propuesta estructurada, validada en el servidor, y persistir importes calculados y retenidos, monto no cubierto, tasa y fuente.
3. Revalidar al cierre con bloqueos de concurrencia y huella de pagos/comisiones. Usar flujo de autorización de Gerencia y egreso de devolución ya existente. No crear ingresos de caja duplicados.
4. Cambiar trigger de anulaciones para que comisiones pagadas no generen nuevas recuperaciones ordinarias y crear evento de conservación. Conservar obligaciones anteriores hasta conciliación y decisión individual; no borrar tablas ni ocultar casos con saldo. Revisar flujo de Finanzas, reportes y portal cliente antes de retirar pestaña.
5. Pruebas aisladas y revisión legal/financiera; no aplicar migraciones en Supabase compartido ni publicar hasta autorización.

## Preparación
301 incorpora un calculador privado puro que no consulta ni modifica tablas. Recibe abono conciliado, comisión confirmada en misma moneda, tasa explícita y procedencia evaluada. No debe usarse como autorización automática. Su salida NO_PROCEDE_POLITICA representa ausencia de retenciones bajo esta política, no determina otras obligaciones contractuales.

## Etapa 302 — implementada en rama, no desplegada
- Registro append-only de borradores de tasa, vigencia propuesta, autor y sustento. No existe operación de activación ni tasa inicial.
- Gerencia puede registrar versiones; Finanzas puede consultar y simular expedientes dentro de su alcance. El backend exige permisos actuales y versión del expediente.
- Panel de Anulaciones con consulta de abonos conciliados y comisiones confirmadas, incluido el desembolso consolidado. Si existe discrepancia, moneda distinta en una comisión pagada o desembolso pendiente, se muestra conciliación requerida. No se imputa comisión no pagada.
- El cálculo es de solo lectura. Aún no sustituye la propuesta operativa ni cambia el cierre, el trigger de recuperaciones ni los registros del cliente. La política requiere aprobación expresa, sustento legal y revisión de vigencia contractual antes de activar cualquier retención.
- Las pruebas usan datos sintéticos y adaptadores de alcance/cobro de cliente; las funciones de desembolso y liquidación de asesores son las reales. Mantener las migraciones 301 y 302 fuera de Supabase compartido hasta aprobar la integración final.
