package monolithe.core_service.dto;

/** Resultado de consulta de identidad o razón social para el formulario de lead. */
public record ConsultaPersonaCrmResponse(String tipoDocumento, String numeroDocumento, String estado,
                                       String fuente, DatosPersonaCrm persona, String razonSocial, String mensaje) {
    /** Construye la respuesta que permite revisar los nombres recuperados. */
    public static ConsultaPersonaCrmResponse encontrada(ConsultaPersonaCrmRequest documento,
                                                        DatosPersonaCrm persona, String fuente) {
        return new ConsultaPersonaCrmResponse(documento.tipoDocumento(), documento.numeroDocumento(),
                "ENCONTRADO", fuente, persona, null, "Datos encontrados. Revisa los nombres antes de registrar el lead.");
    }

    /** Muestra la razón social junto a los datos del contacto del lead. */
    public static ConsultaPersonaCrmResponse rucEncontrado(ConsultaPersonaCrmRequest documento, String razonSocial) {
        return new ConsultaPersonaCrmResponse(documento.tipoDocumento(), documento.numeroDocumento(),
                "ENCONTRADO", "RUC", null, razonSocial, "RUC encontrado. Completa los datos de la persona de contacto.");
    }

    /** Permite continuar el registro manual cuando no se obtienen datos. */
    public static ConsultaPersonaCrmResponse sinDatos(ConsultaPersonaCrmRequest documento, String estado, String mensaje) {
        return new ConsultaPersonaCrmResponse(documento.tipoDocumento(), documento.numeroDocumento(),
                estado, null, null, null, mensaje);
    }
}
