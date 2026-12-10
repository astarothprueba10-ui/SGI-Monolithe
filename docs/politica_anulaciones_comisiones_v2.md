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

## Etapas 303–304 (rama, pendientes de aprobación de CI y despliegue coordinado)
- Gerencia registra borrador y aprueba con MFA específico. Solo vigencias futuras; sin tasa inicial ni aprobación automática. Selección por fecha de firma de contrato único. Legal revisa la cláusula y Gerencia ejecuta el cierre; no se aplica a otros motivos ni contratos anteriores. No existe revocación/rectificación de política aprobada: antes de habilitar uso real, validar reglas de sustitución, excepciones contractuales y autorización legal.
- Finanzas envía propuesta calculada en servidor; el desglose histórico es append-only y se vincula a la huella/versión de la propuesta existente. Se bloquea el dictamen conforme manual si una política aplica y se revalida el cálculo en el cierre. No se generan cobros sin la revisión financiera, legal y administrativa existente. Las comisiones pagadas conciliadas se conservan en nuevas anulaciones; las inconsistencias se mantienen como casos de conciliación, no como cobros autorizados. Recuperaciones previas no se eliminan ni se cancelan automáticamente; se conservan en un histórico.
- Finanzas: reporte informativo por moneda y período de cierre, separado de ingresos y egresos. La devolución ya está en el egreso confirmado. Portal: solo titulares autenticados, en Mi lote, únicamente liquidaciones cerradas con devolución acreditada o cero, sin datos del asesor ni información interna. No sustituye el documento legal.
- Prueba aislada: usa las funciones reales de comisión, desembolso y triggers nuevos, con un adaptador sintético del expediente financiero/comercial. Pendiente probar el flujo completo de Anulaciones real con evidencia legal, reembolso y portal en un entorno dedicado. No usar datos reales como prueba. 303 requiere actualizar Auth Service, Core y Backoffice juntos; 304 requiere también Portal Cliente. Pendiente Excel específico, revisión de productividad e incidencias laborales.

- Excepción contractual: Finanzas puede proponer devolución íntegra con sustento específico aunque exista política por fecha. Debe pasar por dictamen legal y aprobación de Gerencia; no altera el pago al asesor. No se habilitan porcentajes arbitrarios alternativos. La revisión de excepciones parciales negociadas queda pendiente.
