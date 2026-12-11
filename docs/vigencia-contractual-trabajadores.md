# Gestión contractual y acceso de trabajadores

Migración 324, reservada tras las migraciones 318–323 de la rama CMS.
- Los expedientes existentes permanecen pendientes de regularización. Ninguna fecha contractual se deduce del ingreso histórico.
- Altas nuevas: modalidad determinada o indeterminada, inicio igual a la fecha de ingreso; término inclusivo, en America/Lima.
- Renovaciones: periodos separados sin superposición; el primer periodo de regularización puede corresponder a fechas históricas reales.
- La validación laboral existente se amplía y se aplica a inicio de sesión, refresh, creación/activación y JWT.
- El job de pg_cron reconcilia los estados cada minuto. El acceso efectivo se deniega por fecha sin esperar al job.
- La reactivación automática exige que el bloqueo pertenezca a esta política y que no haya restricciones manuales, laborales, de credenciales o de roles. Una cuenta no habilitada previamente no se activa automáticamente.
- La renovación no elimina roles, trabajadores, ventas ni comisiones.
- No aplicar antes de validar los procedimientos en una base de ensayo y desplegar el formulario compatible. La migración debe acompañar al despliegue de alta con contrato.
- Alcance de este primer bloque: contratos e historial de periodos, control de acceso y reconciliación. Las alertas preventivas, adjuntos de contrato y pruebas de caída prolongada del scheduler requieren validación adicional.
