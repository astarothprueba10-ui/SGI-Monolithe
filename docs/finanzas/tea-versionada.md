# Tasa efectiva anual · migración 259
- La configuración de Gerencia recibe la TEA. PostgreSQL calcula su TNA equivalente mensualizable con 12 decimales; el motor francés utiliza esa equivalencia para conservar los cálculos y compatibilidad con snapshots existentes.
- Las políticas anteriores conservan TNA contractual y se muestran con TEA equivalente. Publicar una nueva versión TEA requiere el flujo vigente de autorización TOTP. No se cambian punteros activos ni cuotas históricas por migración.
- La nueva versión guarda TEA y equivalente nominal; los snapshots conservan ambas. El campo nominal es interno, no una segunda tasa a aplicar.
- La TEA de 15% TNA es aproximadamente 16.07545177%. Elegir 15% TEA cambiaría el precio del crédito para nuevos contratos.
- La TCEA con gastos y calendario de flujos y el tratamiento efectivo del interés entre fechas para prepago requieren implementación y pruebas separadas. No habilitar la ejecución monetaria de prepago por esta migración.
