# Ensayo de correos transaccionales
En Docker local, utilizar una dirección propia, previamente vinculada y verificada en el cliente de prueba. No reemplaza el destinatario real ni envía datos a otra dirección.
```powershell
$env:PORTAL_PAYMENT_EMAIL_ENABLED="true"
$env:PORTAL_PAYMENT_EMAIL_TEST_RECIPIENT="tu-correo-verificado"
$env:PORTAL_PAYMENT_EMAIL_RETRY_CODE="PAG-CUO-2026-000039"
$env:PORTAL_REJECTION_EMAIL_ENABLED="false"
docker compose up -d --build --no-deps --force-recreate auth-service
docker compose logs --tail=100 auth-service
```
El código de recuperación es opcional; solo vuelve a encolar una vez un aviso de recepción omitido y cuyo destinatario coincide con la dirección verificada del cliente. Si no coincide, no se recupera nada. Para probar nuevos pagos, dejar la dirección y retirar el código de recuperación. Revisar el log PORTAL_PAGO_CORREO_ACEPTADO y la bandeja real (incluido spam); el proveedor aceptó el correo, no garantiza entrega final. Los logs no incluyen direcciones ni credenciales. Si falla el proveedor, revisar PORTAL_PAGO_CORREO_FALLO o CORREO_HTTPS_RECHAZADO.
Al finalizar:
```powershell
$env:PORTAL_PAYMENT_EMAIL_ENABLED="false"
Remove-Item Env:PORTAL_PAYMENT_EMAIL_TEST_RECIPIENT -ErrorAction SilentlyContinue
Remove-Item Env:PORTAL_PAYMENT_EMAIL_RETRY_CODE -ErrorAction SilentlyContinue
docker compose up -d --no-deps --force-recreate auth-service
```
