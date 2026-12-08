package monolithe.core_service.service;

import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * Portal Cliente: el actor deriva únicamente del JWT verificado por Spring.
 * La función SQL verifica el rol vigente y limita las ventas a su persona.
 */
@Service
@RequiredArgsConstructor
public class PortalClienteService {
    private final JdbcTemplate jdbc;
    private final JsonMapper mapper;
    @org.springframework.beans.factory.annotation.Value("${portal.cuentas.ensayo:false}")
    private boolean cuentasEnsayo;
    private void configurarEnsayo(){if(cuentasEnsayo)jdbc.queryForObject("SELECT set_config('sgi.portal_cuentas_ensayo','on',true)",String.class);}

    @Transactional(readOnly = true)
    public JsonNode resumenPrivado(Long actor) {
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_resumen_v1(CAST(? AS bigint))::text");
    }

    /**
     * 5.4.2: proyectos, lotes y metadatos contractuales de las operaciones
     * vinculadas al JWT. No permite pasar una venta o cliente externo.
     */
    @Transactional(readOnly = true)
    public JsonNode lotesContratosPrivados(Long actor) {
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_lotes_contratos_v1(CAST(? AS bigint))::text");
    }

    /**
     * 5.4.3: actor exclusivo del JWT, sin identificadores de planes, cuotas
     * o compradores proporcionados por el navegador.
     */
    @Transactional(readOnly = true)
    public JsonNode cronogramaPrivado(Long actor) {
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_cronograma_v1(CAST(? AS bigint))::text");
    }

    /** 5.4.4: opciones propias y estado de revisión, sin rutas de Storage. */
    @Transactional(readOnly = true)
    public JsonNode vouchersPrivados(Long actor) {
        configurarEnsayo();
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_vouchers_v1(CAST(? AS bigint))::text");
    }

    /** Crea un intento de carga para una compra/cuota cuya titularidad valida SQL. */
    @Transactional
    public JsonNode prepararVoucherPrivado(Long actor,
            monolithe.core_service.dto.PortalPrepararVoucherRequest req) {
        if (req == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Debe completar la información del comprobante.");
        }
        configurarEnsayo();
        return consultarPrivado(actor, """
                SELECT sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_secuencia_v1(
                    CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar),
                    CAST(? AS bigint),CAST(? AS numeric),CAST(? AS integer),
                    CAST(? AS date),CAST(? AS varchar),CAST(? AS varchar),
                    CAST(? AS varchar),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text)
                )::text
                """,req.idVenta(),req.destino(),req.idCuota(),req.monto(),
                req.idMetodoPago(),req.fechaOperacion(),req.numeroOperacion(),
                req.nombreArchivo(),req.tipoMime(),req.tamanioBytes(),req.idCuenta(),req.tipoPago());
    }

    /** Registro idempotente después de validar el objeto real de Storage. */
    @Transactional
    public JsonNode registrarVoucherPrivado(Long actor,java.util.UUID idCarga,String destino) {
        if (idCarga == null || destino == null
                || (!destino.equals("CUOTA") && !destino.equals("INICIAL"))) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La referencia de comprobante no es válida.");
        }
        configurarEnsayo();
        return consultarPrivado(actor, """
                SELECT public.sp_portal_cliente_registrar_voucher_v1(
                    CAST(? AS bigint),CAST(? AS uuid),CAST(? AS varchar)
                )::text
                """,idCarga,destino);
    }

    /** 5.4.5: solo metadatos de documentos publicados, nunca rutas o hashes. */
    @Transactional(readOnly = true)
    public JsonNode documentosPrivados(Long actor) {
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_documentos_v1(CAST(? AS bigint))::text");
    }

    /** Alertas recalculadas desde cuotas y vouchers reales del actor JWT. */
    @Transactional(readOnly = true)
    public JsonNode alertasPrivadas(Long actor) {
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_alertas_v1(CAST(? AS bigint))::text");
    }

    /** Entrega la ruta SOLO al servidor que firma la URL; jamás al listado público. */
    @Transactional(readOnly = true)
    public JsonNode autorizarDocumentoPrivado(Long actor, String tipo, Long idDocumento) {
        if (tipo == null || (!tipo.equals("CONTRATO") && !tipo.equals("ANEXO"))
                || idDocumento == null || idDocumento <= 0) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND,
                    "Documento no disponible para la cuenta.");
        }
        return consultarPrivado(actor, """
                SELECT public.sp_portal_cliente_autorizar_documento_v1(
                    CAST(? AS bigint),CAST(? AS varchar),CAST(? AS bigint)
                )::text
                """,tipo,idDocumento);
    }

    @Transactional(readOnly = true)
    public JsonNode planoPrivado(Long actor,Long idProyecto) {
        if (idProyecto == null || idProyecto <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Proyecto inválido.");
        }
        return consultarPrivado(actor,
                "SELECT public.sp_portal_cliente_plano_v1(CAST(? AS bigint),CAST(? AS bigint))::text",idProyecto);
    }

    @org.springframework.transaction.annotation.Transactional
    public JsonNode subsanarDatosVoucherPrivado(Long actor,Long voucher,Long cuenta,java.time.LocalDate fecha,String referencia) {
        configurarEnsayo();
        return consultarPrivado(actor,"SELECT sgi_finanzas_privado.sp_portal_subsanar_datos_voucher_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS varchar))::text",voucher,cuenta,fecha,referencia);
    }

    @Transactional(readOnly=true)
    public JsonNode autorizarVoucherPrivado(Long actor,Long voucher,java.util.UUID carga) {
        configurarEnsayo();
        return consultarPrivado(actor,"SELECT sgi_finanzas_privado.sp_portal_autorizar_voucher_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS uuid))::text",voucher,carga);
    }

    @Transactional
    public JsonNode prepararEvidenciaSubsanacion(Long actor,Long voucher,String nombre,String mime,Long bytes) {
        configurarEnsayo();
        return consultarPrivado(actor,"SELECT sgi_finanzas_privado.sp_portal_preparar_evidencia_subsanacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS bigint))::text",voucher,nombre,mime,bytes);
    }
    @Transactional
    public JsonNode subsanarVoucherPrivado(Long actor,Long voucher,Long cuenta,java.time.LocalDate fecha,String referencia,java.util.UUID carga) {
        configurarEnsayo();
        return consultarPrivado(actor,"SELECT sgi_finanzas_privado.sp_portal_subsanar_voucher_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS varchar),CAST(? AS uuid))::text",voucher,cuenta,fecha,referencia,carga);
    }
    @Transactional(readOnly=true)
    public JsonNode asesoresPrivados(Long actor) {
        return consultarPrivado(actor,"SELECT public.sp_portal_asesores_v1(CAST(? AS bigint))::text");
    }
    @Transactional(readOnly=true)
    public JsonNode soportePrivado(Long actor) {
        return consultarPrivado(actor,"SELECT public.sp_portal_soporte_listar_v1(CAST(? AS bigint))::text");
    }
    @Transactional
    public JsonNode crearTicket(Long actor, Long venta, java.util.UUID peticion, String categoria, String asunto, String descripcion) {
        return consultarPrivado(actor,"SELECT public.sp_portal_soporte_crear_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS uuid),CAST(? AS text),CAST(? AS text),CAST(? AS text))::text",venta,peticion,categoria,asunto,descripcion);
    }
    @Transactional(readOnly=true)
    public JsonNode gestionSoporte(Long actor) {
        return consultarPrivado(actor,"SELECT public.sp_gestion_soporte_listar_v1(CAST(? AS bigint))::text");
    }
    @Transactional
    public JsonNode actualizarTicket(Long actor,Long ticket,String estado,String respuesta) {
        return consultarPrivado(actor,"SELECT public.sp_gestion_soporte_actualizar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text))::text",ticket,estado,respuesta);
    }
    @Transactional(readOnly=true)
    public JsonNode perfilesAsesor(Long actor) {
        return consultarPrivado(actor,"SELECT public.sp_gestion_perfiles_asesor_v1(CAST(? AS bigint))::text");
    }
    @Transactional
    public JsonNode guardarPerfilAsesor(Long actor,Long asesor,String descripcion,String foto) {
        if(foto!=null) {
            try {
                int coma=foto.indexOf(',');
                if(coma<0||foto.length()>280000)throw new IllegalArgumentException();
                String mime=foto.substring(0,coma);
                byte[] bytes=java.util.Base64.getDecoder().decode(foto.substring(coma+1));
                boolean jpeg=mime.equals("data:image/jpeg;base64")&&bytes.length>=3&&(bytes[0]&255)==255&&(bytes[1]&255)==216&&(bytes[2]&255)==255;
                boolean png=mime.equals("data:image/png;base64")&&bytes.length>=8&&(bytes[0]&255)==137&&bytes[1]==80&&bytes[2]==78&&bytes[3]==71&&bytes[4]==13&&bytes[5]==10&&bytes[6]==26&&bytes[7]==10;
                boolean webp=mime.equals("data:image/webp;base64")&&bytes.length>=12&&bytes[0]==82&&bytes[1]==73&&bytes[2]==70&&bytes[3]==70&&bytes[8]==87&&bytes[9]==69&&bytes[10]==66&&bytes[11]==80;
                if(!jpeg&&!png&&!webp)throw new IllegalArgumentException();
            } catch(IllegalArgumentException ex) {
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Fotografía no válida. Usa JPG, PNG o WEBP.");
            }
        }
        return consultarPrivado(actor,"SELECT public.sp_gestion_perfil_asesor_guardar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS text))::text",asesor,descripcion,foto);
    }
    private JsonNode consultarPrivado(Long actor, String consulta, Object... parametros) {
        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "Se requiere una sesión de cliente válida.");
        }
        final String respuesta;
        try {
            Object[] valores = new Object[parametros.length + 1];
            valores[0] = actor;
            System.arraycopy(parametros, 0, valores, 1, parametros.length);
            respuesta = jdbc.queryForObject(consulta, String.class, valores);
        } catch (DataAccessException ex) {
            String message = String.valueOf(ex.getMostSpecificCause().getMessage());
            if (message.contains("PORTAL_ACCESO_DENEGADO|")) {
                throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                        "El usuario no tiene una cuenta de cliente activa.", ex);
            }
            if (message.contains("PORTAL_DOCUMENTO_NO_AUTORIZADO|")) {
                throw new ResponseStatusException(HttpStatus.NOT_FOUND,
                        "Documento no disponible para la cuenta.", ex);
            }
            if (message.contains("PORTAL_SOPORTE_INVALIDO|")) {
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los campos de la solicitud o el perfil.",ex);
            }
            if (message.contains("PORTAL_DATOS_INVALIDOS|")) {
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                        "Revise los datos y el formato del comprobante.", ex);
            }
            if (message.contains("PORTAL_VENTA_NO_AUTORIZADA|")
                    || message.contains("PORTAL_PLAN_NO_AUTORIZADO|")
                    || message.contains("PORTAL_CUOTA_NO_AUTORIZADA|")
                    || message.contains("PORTAL_CARGA_NO_AUTORIZADA|")) {
                throw new ResponseStatusException(HttpStatus.FORBIDDEN,
                        "Operación o comprobante no autorizado para esta cuenta.", ex);
            }
            if (message.contains("PORTAL_MONTO_INVALIDO|")
                    || message.contains("PORTAL_CARGA_EXPIRADA|")
                    || message.contains("PORTAL_ARCHIVO_NO_EXISTE|")
                    || message.contains("CUENTA_NO_APTA|") || message.contains("PORTAL_PAGO_DUPLICADO|")) {
                throw new ResponseStatusException(HttpStatus.CONFLICT,
                        "El comprobante no pudo registrarse. Revise el saldo, archivo o número de operación.", ex);
            }
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "No fue posible procesar la solicitud privada.", ex);
        }
        if (respuesta == null) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "No se recibió información del portal.");
        }
        try {
            JsonNode resultado = mapper.readTree(respuesta);
            if (resultado == null || !resultado.isObject()) {
                throw new IllegalStateException("Respuesta de portal inesperada.");
            }
            return resultado;
        } catch (JacksonException ex) {
            throw new IllegalStateException("El resumen del portal no es JSON válido.",ex);
        }
    }
}
