# Financiamiento dinámico y amortizaciones anticipadas — fase 1

Fecha: 2026-12-06. Rama: `Portal-Cliente`. Base auditada: `fc3a7ac785c70b98a30e976a0fd29d8e4a225b3d`.
Relacionado con #33 (generador), #37 (vouchers) y #40 (cronograma del portal). Este documento inicia el diseño y las pruebas; no modifica la base ni habilita operaciones nuevas.

## Diagnóstico verificado en Supabase

- `fn_crm_generar_cronograma_frances_v2` llama a `fn_crm_simular_frances_v3` con 10/12 como tasa porcentual mensual; esta última exige exactamente esa tasa y una inicial mínima de 5000. No reutilizarla para recalcular capital remanente como si fuera una nueva venta.
- `sp_fin_aplicar_pago_confirmado_v1` admite CUOTA e INICIAL, valida permisos finance.view/edit, voucher aprobado, contrato firmado vigente, plan activo, destinos y disponibilidad; usa bloqueo del plan e idempotencia por UUID.
- `sp_portal_cliente_cronograma_v1` consulta cuotas y aplicaciones exclusivamente de la versión seleccionada; el historial financiero debe abarcar la venta y distinguir obligaciones históricas de exigibles.
- `pag_planes_pago` contiene numero_version, es_vigente, fecha_cierre, motivo_cierre y politica_financiera_snapshot. Hay unicidad por venta/versión y venta vigente. El CHECK chk_pag_planes_pago_capital_calculado exige capital_financiado = monto_venta - monto_inicial - monto_reserva_aplicada. No falsear el precio ni la inicial para cumplirlo.
- El catálogo de planes dispone de ACTIVO, ANULADO, COMPLETADO, PENDIENTE y RESUELTO; no existe un estado de sustitución por prepago. El catálogo de aplicaciones dispone de CUOTA, INICIAL, SEPARACION y VENTA_CONTADO, sin amortización extraordinaria.
- `pag_aplicaciones_pago` enlaza pago, plan, cuota opcional, monto y estado activo. `pag_cargas_voucher_cuota` vincula un destino de cuota y `pag_imputaciones_operaciones_v1` identifica solicitudes. Revisar las tablas privadas de cobros agrupados antes de ampliar destinos.

## Decisiones propuestas, sujetas a aprobación contractual

1. Mantener pago regular y adelanto de cuotas con sus reglas actuales; incorporar reducción de plazo, reducción de cuota y liquidación anticipada como intenciones explícitas, registradas antes de la carga del voucher.
2. Simulación no vinculante y sin escrituras. Mostrar fecha efectiva, moneda, versión del plan, capital, interés devengado, imputación, cronograma y ahorro. Recalcular al confirmar; si cambian las condiciones, solicitar conformidad según política aprobada, sin descartar el dinero recibido.
3. No aplicar automáticamente umbrales bancarios a la inmobiliaria. Validar con asesoría legal el cálculo entre vencimientos, orden de imputación de vencidos y mora, pagos adelantados existentes, fecha efectiva frente a fecha de aprobación, contratos históricos, reglas de redondeo y liquidación. No activar el nuevo flujo hasta aprobar dichas reglas.
4. Leer tasa y precisión del contrato/snapshot, no de una constante global. Diferenciar tasa nominal, efectiva y mensual; no deducirlas por aproximación. Preservar vencimientos pactados o aplicar el calendario aprobado.
5. Mantener el importe original de venta y la inicial conciliada. Propuesta técnica a evaluar: ampliar el modelo con un capital de apertura de versión y vínculo a versión anterior, conservando los CHECK de venta original y las invariantes de saldo. No fijar el esquema definitivo sin revisar las consultas dependientes.
6. El plan histórico no es anulable por el solo hecho de sustituirse. Conservar cuotas, aplicaciones y comprobantes previos. Las cuotas futuras sustituidas no serán exigibles. No registrar intereses futuros eliminados como egreso ni como pago.
7. Aprobación en una única transacción: verificar identidad, titularidad, permisos, moneda, voucher y versión esperada; bloquear por venta/plan, comprobar disponibilidad, aplicar pago, cerrar versión anterior y crear siguiente si corresponde, registrar auditoría y evento. Idempotencia por solicitud y pago; impedir doble conciliación. Liquidación total no crea cuotas de cero ni un plan inválido.
8. Reversiones: no borrar aplicaciones históricas ni reactivar versiones sin analizar pagos posteriores. Definir reconstrucción ordenada o bloqueo con resolución financiera auditada. Separar reversión de una aplicación de devolución/anulación de la venta.

## Motor puro: contrato preliminar

Entrada normalizada: saldo de capital a fecha de corte, tasa periódica contractual exacta, cuota de referencia, fechas/plazo restante, importe de amortización neta a capital y modalidad. Intereses devengados y obligaciones previas son insumos determinados por política separada; no se capitalizan implícitamente.

Salida: saldo antes/después, capital amortizado, intereses futuros, cantidad de cuotas, detalle de capital/interés/saldo y última cuota ajustada. Para reducir cuota se conserva el número restante y la última cuota absorbe el redondeo; para reducir plazo se conserva aproximadamente la cuota y se limita la última al saldo más interés. Usar NUMERIC/BigDecimal, validar tasa cero, importes negativos, sobrepago y amortización insuficiente. Invariantes: suma de capital = saldo de apertura, suma de cuotas = capital + interés, saldo final 0, ningún saldo negativo. El ahorro compara intereses futuros de escenarios equivalentes, no principal ni flujos ya devengados.

## Prueba de referencia ejecutada en lectura

Caso ilustrativo sin datos personales: precio 30000, inicial 5000, reserva 0, plazo 12, tasa nominal anual 10%, primera cuota pagada a vencimiento y amortización extraordinaria 6593.70 en esa fecha. Sin mora, gastos ni pagos previos adelantados. No es una prueba de integración ni modifica registros.

| Modalidad | Cuota de referencia | Cuotas restantes | Intereses totales (incluye primera cuota) | Ahorro |
|---|---:|---:|---:|---:|
| Reducción de plazo | 2197.90 | 8 | 813.76 | 560.99 |
| Reducción de cuota | 1568.08 | 11 | 1040.53 | 334.22 |

Capital pendiente tras primera cuota y amortización: 16416.73. Interés original: 1374.75. Una iteración preliminar sin ajuste de última cuota produjo una mensualidad residual por redondeo en la modalidad CUOTA; la prueba corregida cierra en exactamente 11 cuotas.

Consulta de referencia reproducible, exclusivamente SELECT. No es el motor definitivo; usa la tasa fija de este caso y un saldo ya conciliado:

```sql
WITH RECURSIVE original AS (
  SELECT public.fn_crm_simular_frances_v3(30000,0,5000,12,10::numeric/12) j
), base AS (
  SELECT (j->>'cuotaMensual')::numeric cuota,
         (j->>'interesTotal')::numeric interes_original,
         (j->'cuotas'->0->>'interes')::numeric interes_pagado,
         (j->'cuotas'->0->>'saldo')::numeric-6593.70 saldo
  FROM original
), modos AS (
  SELECT 'PLAZO' modo,cuota,saldo,interes_pagado,interes_original FROM base
  UNION ALL
  SELECT 'CUOTA',round(saldo*(10::numeric/1200)/
         (1-power(1+10::numeric/1200,-11)),2),saldo,interes_pagado,interes_original FROM base
), rec AS (
  SELECT modo,cuota,saldo,interes_pagado acumulado,interes_original,0 n FROM modos
  UNION ALL
  SELECT modo,cuota,
    CASE WHEN modo='CUOTA' AND n=10 THEN 0
      ELSE greatest(0,saldo-least(saldo,cuota-round(saldo*10/1200,2))) END,
    acumulado+round(saldo*10/1200,2),interes_original,n+1
  FROM rec WHERE saldo>0 AND n<36
)
SELECT modo,cuota,n cuotas_restantes,acumulado intereses_totales,
       interes_original-acumulado ahorro
FROM rec WHERE saldo=0 ORDER BY modo;
```

## Plan de implementación y criterios de aceptación

| Fase | Entregable | Criterio de salida |
|---|---|---|
| 1 | Auditoría y especificación | Inventario, dependencias y política aprobada; prueba numérica de referencia |
| 2 | Motor de cálculo puro | Pruebas de plazo, cuota, liquidación, tasa cero, precisión, límites y fechas; sin escrituras |
| 3 | Migración de versionamiento y solicitudes | Integridad, historial, una versión vigente, RLS/permisos, migración probada en entorno aislado |
| 4 | Core Service | Simulación autorizada, validación, registro de intención, aprobación atómica, idempotencia |
| 5 | Finanzas y Backoffice | Vouchers, observación, subsanación, rechazo, conciliación, cuentas por cobrar, historial |
| 6 | Portal Cliente | Modalidades, simulación, conformidad, comprobante, ahorro, cronograma y documentos |
| 7 | Reversiones y notificaciones | Anulaciones, pagos posteriores, reintentos, auditoría y notificaciones |
| 8 | Regresión integral | Contado, separación, inicial, cuotas simples/agrupadas/parciales, seguridad entre clientes, amortizaciones múltiples y liquidación |

Pruebas adicionales obligatorias: cambio de plan entre simulación y aprobación, dos aprobaciones simultáneas, UUID repetido con datos distintos, voucher rechazado/observado, pago no aplicado, contrato no vigente, moneda incorrecta, cuotas vencidas, pagos parciales, intereses devengados, reversiones fuera de orden y conservación de comisiones/reportes.

No aplicar migraciones en Supabase compartido ni publicar hasta revisar el entorno y aprobar el diseño. No merge a main ni despliegue. La fase 1 está iniciada; la política y el inventario de dependencias aún no están cerrados.
