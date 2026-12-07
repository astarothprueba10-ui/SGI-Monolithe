# Nomenclatura financiera de consulta — SGI-Monolithe

Formato: TIPO-CONCEPTO-AAAA-ID (ID numérico, mínimo seis dígitos, sin truncar). Año de creación del registro en America/Lima. El identificador es el de la entidad, no el de la venta ni el de la cuota.

| Entidad | Prefijo | ID |
|---|---|---|
| Pago | PAG | id_pago |
| Voucher | VOU | id_voucher |
| Movimiento financiero (estándar para futura integración) | FIN | id_movimiento |

Conceptos: SEP (separación), INI (inicial), CUO (cuota), CON (contado), OTR (sin clasificación). Los códigos de consulta de pagos y vouchers se calculan en el historial a partir del concepto identificado y el ID real; si se reclasifica un pago sin clasificación, el alias puede cambiar. El código original persistido y el ID son las referencias de auditoría. Las búsquedas del historial aceptan ambos códigos. No se cambia la lógica de idempotencia ni se eliminan UUID. No se generan códigos de pago para montos declarados sin pago materializado.

Alcance de esta fase: Historial de cobros, listado y detalle. La extensión a otras pantallas y movimientos financieros, y cualquier cambio de los códigos persistidos, requieren revisar sus contratos de API y dependencias antes de ejecutarse.

## Actualización 255
Portal Cliente persiste los códigos CUO/INI canónicos. Los códigos UUID anteriores se conservan en una tabla privada de auditoría; los IDs y claves de carga siguen intactos. El cronograma usa el código del concepto. El modal no expone el código anterior. Los códigos históricos de otros flujos que pudieran servir como claves de negocio no se reescriben en esta migración.
