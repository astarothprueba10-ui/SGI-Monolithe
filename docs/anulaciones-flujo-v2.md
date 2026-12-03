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

## Política normativa acordada (Perú, 2026-12-03)

La política del sistema será la legislación peruana y las condiciones contractuales válidas, no una penalidad fija del 100%. La siguiente matriz es una especificación funcional conservadora, pendiente de validación por asesoría legal de los documentos reales de cada operación.

| Caso | Detección | Decisión y ejecución |
|---|---|---|
| Separación vencida | Automática al superar el plazo | Caducidad comercial; no equivale a pérdida automática del abono. Revisar condiciones informadas y aceptadas, arras si proceden, y posible compromiso jurídico previo a liberar el inmueble. |
| Tres cuotas consecutivas vencidas | Expediente automático | Evaluar resolución o exigencia del saldo, cláusulas que limiten la resolución y forma de notificación; no extinguir automáticamente el contrato. |
| Tres cuotas vencidas no consecutivas | Evaluación manual | Mismo análisis legal; el art. 1561 no exige consecutividad. |
| Desistimiento o mutuo acuerdo | Solicitud manual | Revisar si existe contrato y si procede el acuerdo de extinción; no presumir derecho automático de desistimiento ni a retener dinero. |
| Incumplimiento del proveedor | Solicitud manual | Evaluar restitución, intereses, compensaciones y demás derechos aplicables. |

### Requisitos para la fase de ejecución financiera y contractual
- Regla general de restitución en resolución por impago (art. 1563), con compensaciones, indemnizaciones y pactos válidos según el caso. No fijar retención porcentual por defecto. Las propuestas financieras no son decisiones ejecutables.
- Toda retención debe documentar fundamento contractual/normativo, importe y cálculo, condiciones informadas al cliente y dictamen legal cuando corresponda. El art. 1346 permite reducción judicial de penalidades excesivas; controlar cláusulas abusivas conforme a Ley 29571, arts. 49–51. Las arras tienen requisitos y efectos propios (arts. 1477–1483); no presumir que toda separación tiene esa naturaleza.
- Antes de resolver una venta: revisar art. 1562, contrato, mecanismo aplicable (mutuo disenso, resolución judicial, requerimiento notarial art. 1429 con plazo no menor a 15 días o cláusula resolutoria expresa art. 1430 con comunicación), acreditación de su eficacia y titularidad registral/posesión. No imponer carta notarial de 15 días a todos los mecanismos.
- El cierre definitivo debe requerir evidencia de regularización jurídica y financiera, resolución de cobros pendientes, versión vigente, autorización independiente y verificación de disponibilidad jurídica del lote. La firma notarial no vuelve imposible la resolución; tampoco basta cambiar un estado de software.
- Preservar los pagos originales; una retención no crea un ingreso nuevo; un reembolso exige evidencia de egreso real y conciliación. Contemplar por separado los intereses y otras obligaciones que excedan el principal recibido, no soportados todavía por la propuesta actual.
- Antes de activar nuevas automatizaciones revisar el proceso existente de caducidad de separaciones para que no libere lotes con compromisos jurídicos. No modificar retrospectivamente condiciones aceptadas ni regularizar históricamente fondos sin revisión individual.

### Referencias
- Código Civil, Decreto Legislativo 295: arts. 1313, 1346, 1428–1430, 1477–1483 y 1561–1563. Texto actualizado: https://diariooficial.elperuano.pe/Normas/obtenerDocumento?idNorma=60
- Ley 29571, Código de Protección y Defensa del Consumidor: https://busquedas.elperuano.pe/dispositivo/NL/538113-1
- Indecopi, guía y recomendaciones inmobiliarias: https://www.gob.pe/institucion/indecopi/noticias/1027833-el-indecopi-presento-la-guia-sobre-productos-y-servicios-inmobiliarios

**Estado:** especificación normativa, no certificación de conformidad legal ni implementación de la ejecución definitiva. Migraciones 199–201 pendientes de validación y aplicación. No aprobar devoluciones, retenciones ni resoluciones automáticamente.


## Actualización de implementación: migraciones 199–204

Las seis migraciones se aplicaron en Supabase. La detección de tres cuotas consecutivas está programada cada 15 minutos; la caducidad de separaciones conserva su programación anterior. La aprobación y la ejecución son etapas distintas. La bandeja de regularizaciones exige propuesta financiera vigente, acreditación jurídica, autorización de Gerencia, verificación independiente del egreso real (si corresponde) y cierre. No se ordenan transferencias desde SIGI ni se generan nuevos ingresos por retención. La regularización de una separación ya vencida no altera su lote. Los nuevos cobros y aplicaciones quedan bloqueados según el estado de la operación mediante controles en base de datos.

Validación realizada: instalación de migraciones, consultas de expedientes y permisos, RLS y presencia de los cuatro triggers. Antes y después: 12 pagos, 12 vouchers, 1 aplicación, 1 movimiento, 3 expedientes. No se ejecutaron anulaciones ni devoluciones de prueba. La base compartida no dispone de rama aislada. Quedan pendientes la compilación, pruebas integrales transaccionales en un entorno aislado y asignación de usuarios independientes de Legal y Finanzas. Las dos separaciones antiguas suman S/ 1,000 confirmados sin conciliación; requieren verificación individual. La liquidación actual distribuye el principal recibido y registra una devolución acreditada por expediente; intereses adicionales, indemnizaciones superiores al principal, pagos fraccionados y revisión jurídica de condiciones reales requieren tratamiento adicional. No constituye certificación legal. No se ha desplegado ni modificado main.
