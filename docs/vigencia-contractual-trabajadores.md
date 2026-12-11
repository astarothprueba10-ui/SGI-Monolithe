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
- Alcance de este primer bloque: contratos e historial de periodos, control de acceso y reconciliación. Incluye alertas de 30, 15, 7 y 1 día y aviso posterior al vencimiento, con deduplicación. El cese termina los periodos vigentes y futuros. Los validadores deben utilizar la fecha de emisión de la sesión para impedir que se reviva después de una interrupción. Los adjuntos PDF se mantienen como mejora opcional. Se requiere prueba integral de autenticación y CRM en ensayo.

- Los JWT y refresh tokens consultan la fecha de inicio de la cadena contractual continua, además de la versión de sesión. El trigger de asignaciones CRM impide nuevas asignaciones a asesores con contrato vencido sin eliminar las anteriores.
- El alta requiere migración y Backoffice compatibles; los tres servicios Java que validan JWT deben actualizarse después de instalar la función sobrecargada de tres parámetros. La migración conserva la función de dos parámetros para compatibilidad de despliegue.

## Cierre de regularización (325)
La migración exige que todos los trabajadores tengan historial y vigencia obligatoria; aborta si queda alguno pendiente. Se preserva el historial. La columna anterior queda restringida a true por compatibilidad. Nuevos periodos deben iniciar hoy o después (America/Lima), sin solaparse. El vencimiento tampoco puede ser pasado. La interfaz confirma con una única acción principal en el pie, muestra el toast y cierra al guardar. No se alteran permisos.

## Pruebas de despliegue (326)
El estado laboral ACTIVO no sustituye la vigencia contractual. Si el inicio es futuro, el acceso y el alta de cuenta permanecen bloqueados hasta las 00:00 de ese día en Lima. El alta preselecciona el día de Perú y advierte sobre el inicio futuro. El selector recibe estado, fecha de inicio y acceso laboral sin cambiar elegibilidad. El historial muestra nombre del responsable junto al ID conservado en auditoría. Los instantes de registro se presentan en Lima; fechas de contrato se conservan como fechas calendario.
