# Documento y autocompletado en Nuevo lead

## Comportamiento

El tipo y el número de documento son los primeros campos del formulario.
Se conservan DNI, carné de extranjería, pasaporte y RUC.

Al completar un documento válido, se espera medio segundo para consultar.
Primero se buscan los nombres de una persona y un documento activos en Monolithe.
Si no existe un registro local y el tipo es DNI o RUC, se consulta Endpoint.pe.

| Documento | Fuente de autocompletado |
| --- | --- |
| DNI | Nombres de Monolithe o de Endpoint.pe |
| RUC 10 | Nombres del titular de Monolithe o del DNI asociado en Endpoint.pe |
| RUC 20 | Razón social de Endpoint.pe en el mensaje de consulta |
| CE y pasaporte | Registros existentes de Monolithe |

Se completan los campos vacíos de nombres y apellidos. Para un RUC 10 sin
registro local, se confirma primero el RUC y luego se busca el DNI del titular.
Si el DNI también requiere una consulta externa, se usan los dos servicios de
Endpoint.pe. Si no se recuperan los nombres por separado, el mensaje muestra el
nombre registrado para completar el formulario manualmente. Al guardar se
mantiene el RUC ingresado como documento del lead.

El resultado externo de un RUC 20 muestra la razón social bajo el documento.
Los datos de la persona de contacto se completan en el formulario.

Cambiar de documento retira los nombres que se completaron automáticamente,
conserva las correcciones manuales y descarta las respuestas de consultas anteriores.
Cerrar el formulario cancela la consulta. No se permite guardar mientras se consulta.
Si no hay coincidencia, falta la clave o falla la red, se puede continuar manualmente.

## Servidor y permisos

`POST /api/core/crm/personas/consultar` requiere autenticación y `crm.create`.
El cuerpo contiene `tipoDocumento` y `numeroDocumento`. Se valida el formato antes
de consultar y se conserva el documento como texto, incluidos los ceros iniciales.

El resultado incluye `estado`, `fuente`, `persona`, `razonSocial` y `mensaje`,
junto al documento. Los estados son `ENCONTRADO`, `NO_ENCONTRADO`,
`NO_DISPONIBLE` y `RUC_INVALIDO`. Para la consulta externa se verifica el
prefijo y el dígito de control del RUC.
La consulta no crea personas, no verifica documentos ni modifica registros.
La respuesta usa `Cache-Control: no-store`. La búsqueda SQL selecciona solo nombres,
usa parámetros y limita el resultado a una persona activa.

El cliente de Endpoint.pe comprueba que el DNI o RUC devuelto coincida con
el solicitado. Usa HTTPS con redirecciones deshabilitadas y tiempos de espera
de 3 segundos para conexión y 5 segundos para lectura. La autorización viaja
en la cabecera desde el servidor. Los fallos se registran con el tipo de
documento y un código de diagnóstico.

## Configuración de la consulta externa

Crea una cuenta en Endpoint.pe y genera una API key con acceso a DNI y RUC.
Agrega la variable `ENDPOINT_PE_API_TOKEN` al archivo local `.secret/supabase.env`
y pon la clave generada como valor. Conserva las demás variables del archivo.
[Panel de Endpoint.pe](https://app.endpoint.pe/)

```dotenv
ENDPOINT_PE_API_TOKEN=TU_CLAVE_DE_ENDPOINT_PE
```

Docker Compose carga el archivo solo en `core-service` y Git ignora la carpeta
`.secret/`. En Linux, usa permisos 600 para el archivo.

Reconstruye los servicios desde la raíz del proyecto.

```powershell
docker compose up -d --build backoffice core-service
```

Después de activar el token, prueba un DNI que aún no esté en Monolithe en
`Nuevo lead` y `Nuevo trabajador`. En `Nuevo lead`, prueba un RUC válido y
comprueba la razón social. Puedes continuar manualmente cuando el proveedor
esté fuera de servicio, no tenga coincidencias o agote el saldo.

Para diagnosticar una consulta sin servicio, revisa el motivo registrado en
`core-service`. Los códigos `TOKEN_AUSENTE`, `HTTP_401`, `HTTP_402` y
`HTTP_403` indican problemas de configuración, acceso o saldo.
[Códigos del proveedor](https://endpoint.pe/docs/errores)

```powershell
docker compose logs --since 15m core-service | Select-String 'CONSULTA_DOCUMENTO_NO_DISPONIBLE'
```

## Verificaciones

```powershell
npm --prefix apps/backoffice run test:lead-identity
npm --prefix apps/backoffice run build
npm --prefix tests/responsive ci
npm --prefix tests/responsive run install:browser
npm --prefix tests/responsive test -- --config=leadIdentity.config.ts
mvn -f services/core-service/pom.xml "-Dtest=CrmPersonaConsultaServiceTest,EndpointPeDocumentoClientTest,CrmPersonaConsultaControllerTest" test
```

Pasaron 6 pruebas unitarias del cliente y 60 pruebas de navegador en anchos
320, 390, 640, 768, 1024 y 1365, usando respuestas e identidades simuladas.
Pasaron 32 pruebas del servidor, incluidas permisos, prioridad de datos locales,
credenciales ausentes, errores, timeout y rechazo de datos de otro documento.
La compilación del backoffice terminó correctamente.

Los módulos nuevos pasan la comprobación de tipos. El chequeo global conserva
8 errores previos del commit base; se comprobó que el cambio no introduce nuevos.
Las pruebas Maven y la compilación completa de fuentes se ejecutaron con Java 17
mediante opciones de comando; el POM conserva Java 21. La compilación de producción
con Java 21 queda por confirmar en el entorno Docker del proyecto.
