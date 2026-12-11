package monolithe.core_service.service;

import lombok.RequiredArgsConstructor;
import monolithe.core_service.dto.FormalizarVentaCrmRequest;
import monolithe.core_service.dto.CancelarVentaPendienteRequest;
import monolithe.core_service.dto.RegistrarEvidenciaContratoRequest;
import monolithe.core_service.dto.ConfirmarFirmaContratoRequest;
import monolithe.core_service.dto.RegistrarSeparacionCrmRequest;
import monolithe.core_service.dto.RevisarVoucherSeparacionRequest;

import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@Service
@RequiredArgsConstructor
public class CrmVentaService {

    private static final org.slf4j.Logger LOG = org.slf4j.LoggerFactory.getLogger(CrmVentaService.class);
    private final JdbcTemplate jdbc;
    private final JsonMapper jsonMapper;

    /**
     * Historial de operaciones del lote. Los estados son actuales, no eventos de
     * cambio.
     */

    /** Historial comercial del lote, consultado mediante función almacenada. */
    @Transactional(readOnly = true)
    public JsonNode historialComercialLote(Long actor, Long idLote) {

        validarActor(actor);

        if (idLote == null || idLote <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de lote invalido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_historial_comercial_lote_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idLote);
    }

    @Transactional(readOnly = true)
    public JsonNode validar(
            Long actor,
            FormalizarVentaCrmRequest req) {

        validarActor(actor);

        if (req == null
                || req.idProspecto() == null
                || req.idLote() == null
                || req.modalidad() == null
                || req.montoTotal() == null) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Datos obligatorios de venta incompletos.");
        }

        JsonNode validacion = ejecutar("""
                SELECT public.sp_crm_validar_formalizacion_v10(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS numeric),
                    CAST(? AS numeric),
                    CAST(? AS integer),
                    CAST(? AS numeric)
                )::text
                """,
                actor,
                req.idProspecto(),
                req.idLote(),
                req.modalidad(),
                req.montoTotal(),
                req.montoInicial(),
                req.numeroCuotas(),
                req.tasaInteresMensualPct());
        validarPoliticaComercialNueva(req.idLote(),req.idProspecto(),true);
        return validacion;
    }

    @Transactional(readOnly = true)
    public JsonNode listarLotesReservadosDelProspecto(
            Long actor, Long idProspecto) {

        validarActor(actor);

        if (idProspecto == null || idProspecto <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de prospecto invalido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_lotes_reservados_prospecto_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idProspecto);
    }

    /** Expediente contractual editable, delimitado por cartera y permiso sales.create en BD. */
    @Transactional(readOnly = true)
    public JsonNode datosCompradorParaVenta(Long actor, Long idProspecto) {
        validarActor(actor);
        if (idProspecto == null || idProspecto <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Prospecto invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_datos_comprador_para_venta_v3(
                    CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idProspecto);
    }

    /** Obtiene las reservas vigentes del prospecto con proyecto, etapa y abono acreditado. */
    @Transactional(readOnly = true)
    public JsonNode listarReservasVigentesParaVenta(Long actor, Long idProspecto) {
        validarActor(actor);
        if (idProspecto == null || idProspecto <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador del prospecto invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_reservas_vigentes_para_venta_v2(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor, idProspecto);
    }

    @Transactional(readOnly = true)
    public JsonNode verificarComprador(
            Long actor,
            Long idProspecto) {

        validarActor(actor);

        if (idProspecto == null || idProspecto <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de prospecto invalido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_verificar_conversion_comprador_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idProspecto);
    }

    @Transactional
    public JsonNode registrarVentasMultiples(Long actor,JsonNode request) {
        validarActor(actor);
        if(request==null || !request.isArray() || request.size()<1 || request.size()>20
            || request.toString().length()>400000)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise las condiciones de los lotes.");
        for(JsonNode v:request) if(v.path("datosPago").path("comprobantes").size()>0&&v.path("datosPago").path("idCuentaFinanciera").asLong(0)<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione la cuenta receptora de cada venta.");
        return ejecutar("""
            SELECT public.sp_crm_registrar_ventas_multiples_v2(
              CAST(? AS bigint),CAST(? AS jsonb))::text
            """,actor,request.toString());
    }

    @Transactional
    public JsonNode registrarVentaPendiente(
            Long actor,
            FormalizarVentaCrmRequest req) {

        validarActor(actor);

        if (req == null
                || req.idProspecto() == null
                || req.idLote() == null
                || req.modalidad() == null
                || req.montoTotal() == null) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Datos obligatorios de venta incompletos.");
        }

        if (req.datosComprador() == null || !req.datosComprador().isObject()
                || req.datosComprador().toString().length() > 15000
                || req.datosComprador().path("idProspecto").asLong() != req.idProspecto()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Revise la ficha contractual del comprador antes de registrar.");
        }
        if (!req.datosComprador().path("identidadVerificada").isBoolean()
                || !req.datosComprador().path("identidadVerificada").asBoolean()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El asesor debe confirmar la verificacion del documento del comprador.");
        }
        if (req.datosPago() == null || !req.datosPago().isObject()
                || req.datosPago().toString().length() > 16000) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Indique metodo de pago y comprobantes de la venta.");
        }
        if(req.datosPago().path("comprobantes").size()>0&&req.datosPago().path("idCuentaFinanciera").asLong(0)<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione una cuenta receptora.");
        return ejecutar("""
                SELECT public.sp_crm_registrar_venta_pendiente_v14(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS numeric),
                    CAST(? AS numeric),
                    CAST(? AS integer),
                    CAST(? AS numeric),
                    CAST(? AS text),
                    CAST(? AS jsonb),
                    CAST(? AS jsonb)
                )::text
                """,
                actor,
                req.idProspecto(),
                req.idLote(),
                req.modalidad(),
                req.montoTotal(),
                req.montoInicial(),
                req.numeroCuotas(),
                req.tasaInteresMensualPct(),
                req.observaciones(),
                req.datosComprador().toString(),
                req.datosPago().toString());
    }

    @Transactional(readOnly = true)
    public void validarSeparacionPreviaCarga(
            Long actor, Long idProspecto, Long idLote) {

        validarActor(actor);

        if (idProspecto == null || idProspecto <= 0
                || idLote == null || idLote <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Prospecto y lote son obligatorios.");
        }

        JsonNode resultado = ejecutar("""
                SELECT public.sp_crm_validar_preparacion_comprobante_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor, idProspecto, idLote);

        if (!resultado.path("autorizado").asBoolean(false)) {
            throw new ResponseStatusException(
                    HttpStatus.FORBIDDEN,
                    "No autorizado para preparar el comprobante.");
        }
        validarPoliticaComercialNueva(idLote,idProspecto,false);
    }

    private void validarPoliticaComercialNueva(Long lote,Long prospecto,boolean conversion) {
        try {
            jdbc.queryForObject("""
                SELECT CASE WHEN ? AND EXISTS(
                    SELECT 1 FROM public.ven_reservas r
                    JOIN public.cfg_estados_reserva er USING(id_estado_reserva)
                    JOIN public.crm_prospectos p ON p.id_persona=r.id_persona
                    WHERE p.id_prospecto=? AND p.activo AND r.id_lote=?
                      AND er.codigo IN ('PENDIENTE','VIGENTE') AND r.fecha_vencimiento>now()
                ) THEN NULL ELSE public.fn_inm_comercial_snapshot_v1(?,(
                   SELECT id_moneda FROM public.cfg_monedas WHERE codigo='PEN' AND activo
                ))::text END
                """,String.class,conversion,prospecto,lote,lote);
        } catch (DataAccessException ex) {
            throw traducirError(ex);
        }
    }

    @Transactional
    public JsonNode registrarSeparacion(
            Long actor,
            RegistrarSeparacionCrmRequest request) {
        validarActor(actor);
        validarDatosSeparacion(request);
        return ejecutar("""
                SELECT public.sp_crm_registrar_separacion_v2(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS numeric),
                    CAST(? AS text),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS bigint),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                request.idProspecto(),
                request.idLote(),
                request.metodoPago(),
                request.numeroOperacion(),
                request.monto(),
                request.observaciones(),
                request.claveArchivo(),
                request.nombreArchivo(),
                request.tipoMime(),
                request.tamanioBytes(),
                request.hashSha256());
    }

    @Transactional
    public JsonNode cambiarLoteInteres(Long actor, Long prospecto, Long proyecto, Long lote, Long anterior, String motivo) {
        validarActor(actor);
        if (prospecto==null || proyecto==null || lote==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione el lote de interés.");
        // La primera asignación tiene un motivo de auditoría generado por el sistema.
        // El procedimiento SQL verifica que el anterior coincida con el interés real.
        if(anterior==null) motivo="Registro inicial de lote de interés desde Separaciones y Ventas";
        else if(motivo==null||motivo.trim().length()<5||motivo.trim().length()>500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Indique el motivo del cambio de lote.");
        return ejecutar("""
            SELECT public.sp_crm_cambiar_lote_interes_v1(CAST(? AS bigint),CAST(? AS bigint),
                CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text
            """,actor,prospecto,proyecto,lote,anterior,motivo);
    }

    @Transactional(readOnly=true)
    public JsonNode buscarSeparacionAcumulada(Long actor, monolithe.core_service.dto.RegistrarSeparacionAcumuladaRequest req) {
        validarActor(actor);
        try {
            return ejecutar("""
                SELECT public.sp_crm_buscar_separacion_acumulada_v1(
                    CAST(? AS bigint),CAST(? AS uuid),CAST(? AS bigint),
                    CAST(? AS jsonb),CAST(? AS jsonb),CAST(? AS text))::text
                """,actor,req.idSolicitud().toString(),req.idProspecto(),
                jsonMapper.writeValueAsString(req.lotes()),jsonMapper.writeValueAsString(req.abonos()),req.observaciones());
        } catch(JacksonException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"No se pudo interpretar la solicitud.");
        }
    }

    @Transactional
    public JsonNode registrarSeparacionAcumulada(Long actor, monolithe.core_service.dto.RegistrarSeparacionAcumuladaRequest req) {
        validarActor(actor);
        try {
            return ejecutar("""
                SELECT public.sp_crm_registrar_separacion_acumulada_v1(
                    CAST(? AS bigint),CAST(? AS uuid),CAST(? AS bigint),
                    CAST(? AS jsonb),CAST(? AS jsonb),CAST(? AS text))::text
                """,actor,req.idSolicitud().toString(),req.idProspecto(),
                jsonMapper.writeValueAsString(req.lotes()),jsonMapper.writeValueAsString(req.abonos()),req.observaciones());
        } catch(JacksonException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"No se pudieron interpretar los lotes o abonos.");
        }
    }

    /** Una única transacción: si falla un lote, no queda ninguna reserva ni pago parcial. */
    @Transactional
    public JsonNode registrarSeparacionesMultiples(Long actor, java.util.List<RegistrarSeparacionCrmRequest> lotes) {
        validarActor(actor);
        if (lotes==null || lotes.size()<2 || lotes.size()>20)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione entre 2 y 20 lotes.");
        var ids=new java.util.HashSet<Long>();
        var archivos=new java.util.HashSet<String>();
        var referencias=new java.util.HashSet<String>();
        Long prospecto=lotes.get(0).idProspecto();
        for (var req:lotes) {
            validarDatosSeparacion(req);
            if (!java.util.Objects.equals(prospecto,req.idProspecto()) || !ids.add(req.idLote()) || !archivos.add(req.claveArchivo()))
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Cada lote debe ser único y pertenecer a la misma operación.");
            if (req.numeroOperacion()!=null && !req.numeroOperacion().isBlank() &&
                    !referencias.add(req.numeroOperacion().trim().toUpperCase(java.util.Locale.ROOT)))
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Cada pago debe tener su propia referencia de operación.");
        }
        var resultados=jsonMapper.createArrayNode();
        for (var req:lotes.stream().sorted(java.util.Comparator.comparing(RegistrarSeparacionCrmRequest::idLote)).toList())
            resultados.add(registrarSeparacion(actor,req));
        return resultados;
    }

    private void validarDatosSeparacion(RegistrarSeparacionCrmRequest req) {
        if (req == null || req.idProspecto() == null || req.idProspecto() <= 0
                || req.idLote() == null || req.idLote() <= 0
                || req.monto() == null || req.monto().signum() <= 0 || req.monto().stripTrailingZeros().scale() > 2
                || req.metodoPago() == null || req.metodoPago().isBlank()
                || req.claveArchivo() == null || req.claveArchivo().isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Datos de separacion invalidos.");
        }
    }

    @Transactional
    public JsonNode conciliarPagoSeparacion(
            Long actor,
            Long idPago,
            Long idCuentaFinanciera,
            Long idCategoria) {

        validarActor(actor);

        if (idPago == null || idPago <= 0
                || idCuentaFinanciera == null || idCuentaFinanciera <= 0
                || idCategoria == null || idCategoria <= 0) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Pago, cuenta financiera y categoría son obligatorios.");
        }

        return ejecutar("""
                SELECT public.sp_finanzas_conciliar_pago_confirmado_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idPago,
                idCuentaFinanciera,
                idCategoria);
    }

    @Transactional(readOnly = true)
    public JsonNode listarConciliacionesSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v1(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta);
    }

    @Transactional(readOnly = true)
    public JsonNode listarConciliacionesSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long idProyecto) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v2(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,idProyecto);
    }

    @Transactional(readOnly = true)
    public JsonNode listarConciliacionesSeparacion(
            Long actor,
            String estado,
            String busqueda,
            Integer pagina,
            Integer tamano) {

        validarActor(actor);

        return ejecutar("""
                SELECT public.sp_finanzas_listar_conciliaciones_separacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor,
                estado,
                busqueda,
                pagina,
                tamano);
    }

    @Transactional(readOnly = true)
    public JsonNode listarVouchersSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v1(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta);
    }

    @Transactional(readOnly = true)
    public JsonNode listarVouchersSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long idProyecto) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v2(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,idProyecto);
    }

    @Transactional(readOnly = true)
    public JsonNode listarVouchersSeparacion(
            Long actor, String estado, String busqueda, Integer pagina, Integer tamano) {
        validarActor(actor);
        return ejecutar("""
                SELECT public.sp_finanzas_listar_vouchers_separacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor, estado, busqueda, pagina, tamano);
    }

    /** Inicial adicional de contrato ya firmado: no incluye reserva S/500. */
    @Transactional(readOnly = true)
    public JsonNode opcionesRegistroVoucherInicial(Long actor,String busqueda,Integer limite) {
        validarActor(actor);
        int cantidad=limite==null?60:limite;
        if(cantidad<1||cantidad>100||(busqueda!=null&&busqueda.length()>120))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de iniciales inválidos.");
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_opciones_inicial_venta_v2(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS integer)
            )::text
            """,actor,busqueda,cantidad);
    }

    /** Reserva carga documental del abono a inicial; todavía no crea un pago. */
    @Transactional
    public JsonNode prepararCargaVoucherInicial(Long actor,
            monolithe.core_service.dto.PrepararCargaVoucherInicialRequest req) {
        validarActor(actor);
        if(req==null||req.idVenta()==null||req.idVenta()<=0
          ||req.idPlanPago()==null||req.idPlanPago()<=0
          ||req.monto()==null||req.monto().signum()<=0||req.monto().scale()>2
          ||req.idMetodoPago()==null||req.idMetodoPago()<=0
          ||req.fechaOperacion()==null
          ||req.nombreArchivo()==null||req.nombreArchivo().isBlank()
          ||req.nombreArchivo().length()>180||req.tipoMime()==null
          ||req.tamanioBytes()==null||req.tamanioBytes()<1
          ||req.tamanioBytes()>5242880L
          ||(req.numeroOperacion()!=null&&req.numeroOperacion().length()>100))
          throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos del comprobante de inicial inválidos.");
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_preparar_inicial_venta_v2(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
              CAST(? AS numeric),CAST(? AS integer),CAST(? AS date),
              CAST(? AS varchar),CAST(? AS varchar),CAST(? AS varchar),
              CAST(? AS bigint)
            )::text
            """,actor,req.idVenta(),req.idPlanPago(),req.monto(),
             req.idMetodoPago(),req.fechaOperacion(),req.numeroOperacion(),
             req.nombreArchivo(),req.tipoMime(),req.tamanioBytes());
    }

    /** Finaliza carga privada de inicial sin aplicar ni confirmar dinero. */
    @Transactional
    public JsonNode registrarVoucherInicialPendiente(Long actor,java.util.UUID idCarga) {
        validarActor(actor);
        if(idCarga==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Referencia de carga inválida.");
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_registrar_inicial_venta_v2(
              CAST(? AS bigint),CAST(? AS uuid)
            )::text
            """,actor,idCarga);
    }

    /** Cuotas disponibles y métodos de pago para registrar un comprobante. */
    @Transactional(readOnly = true)
    public JsonNode opcionesRegistroVoucherCuota(Long actor, String busqueda, Integer limite) {
        validarActor(actor);
        int cantidad=limite==null?60:limite;
        if(cantidad<1||cantidad>100||(busqueda!=null&&busqueda.length()>120))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de cuotas inválidos.");
        return ejecutar("""
            SELECT public.sp_fin_opciones_registro_cuota_v1(
                CAST(? AS bigint),CAST(? AS varchar),CAST(? AS integer)
            )::text
            """,actor,busqueda,cantidad);
    }

    /** La preautorización no inserta pagos ni aplicaciones contables. */
    @Transactional
    public JsonNode prepararCargaVoucherCuota(
            Long actor,monolithe.core_service.dto.PrepararCargaVoucherCuotaRequest req) {
        validarActor(actor);
        if(req==null||req.idVenta()==null||req.idVenta()<=0
                ||req.idCuota()==null||req.idCuota()<=0
                ||req.monto()==null||req.monto().signum()<=0
                ||req.monto().scale()>2
                ||req.idMetodoPago()==null||req.idMetodoPago()<=0
                ||req.fechaOperacion()==null
                ||req.nombreArchivo()==null||req.nombreArchivo().isBlank()
                ||req.nombreArchivo().length()>180
                ||req.tipoMime()==null
                ||req.tamanioBytes()==null||req.tamanioBytes()<1
                ||req.tamanioBytes()>5242880L
                ||(req.numeroOperacion()!=null&&req.numeroOperacion().length()>100)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos del comprobante de cuota inválidos.");
        }
        return ejecutar("""
          SELECT public.sp_fin_preparar_carga_voucher_cuota_v1(
            CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
            CAST(? AS numeric),CAST(? AS integer),CAST(? AS date),
            CAST(? AS varchar),CAST(? AS varchar),
            CAST(? AS varchar),CAST(? AS bigint)
          )::text
          """,actor,req.idVenta(),req.idCuota(),req.monto(),
            req.idMetodoPago(),req.fechaOperacion(),req.numeroOperacion(),
            req.nombreArchivo(),req.tipoMime(),req.tamanioBytes());
    }

    @Transactional
    public JsonNode prepararCobroCuotas(Long actor, JsonNode req) {
        validarActor(actor);
        if(req==null||!req.isObject()||req.toString().length()>25000)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Solicitud de cobro inválida.");
        return ejecutar("""
          SELECT sgi_finanzas_privado.sp_fin_preparar_cobro_cuotas_v2(CAST(? AS bigint),CAST(? AS jsonb))::text
          """,actor,req.toString());
    }

    @Transactional(readOnly=true)
    public JsonNode rutaArchivoCobroCuotas(Long actor,Long voucher,java.util.UUID archivo) {
        validarActor(actor);
        if(voucher==null||voucher<=0||archivo==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Documento inválido.");
        return ejecutar("""
          SELECT sgi_finanzas_privado.sp_fin_ruta_archivo_cuotas_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS uuid))::text
          """,actor,voucher,archivo);
    }

    /** Finalización idempotente: solo REGISTRADO/PENDIENTE, sin imputar cuota. */
    @Transactional
    public JsonNode registrarVoucherCuotaPendiente(Long actor,java.util.UUID idCarga) {
        validarActor(actor);
        if(idCarga==null) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "Identificador de carga inválido.");
        return ejecutar("""
          SELECT public.sp_fin_registrar_voucher_cuota_pendiente_v1(
            CAST(? AS bigint),CAST(? AS uuid)
          )::text
          """,actor,idCarga);
    }

    /** Cierre 5.3.5: conciliación informativa, sin escrituras en el libro mayor. */
    @Transactional(readOnly = true)
    public JsonNode conciliacionFinanciera(Long actor,String estado,String busqueda,
            Integer pagina,Integer tamano) {
        return conciliacionFinanciera(actor,estado,busqueda,pagina,tamano,null);
    }

    @Transactional(readOnly = true)
    public JsonNode conciliacionFinanciera(Long actor,String estado,String busqueda,
            Integer pagina,Integer tamano,String ambito) {
        validarActor(actor);
        String filtro=estado==null?"TODOS":estado;
        String buscar=busqueda==null?"":busqueda.trim();
        int pag=pagina==null?1:pagina;
        int size=tamano==null?20:tamano;
        if(!java.util.Set.of("TODOS","CON_ALERTA","SIN_ALERTA").contains(filtro)
                ||buscar.length()>120||pag<1||pag>10000||size<1||size>100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de conciliación inválidos.");
        }
        if (ambito!=null) {
            if (!java.util.Set.of("TODOS","SEPARACION","VENTA","CUOTA").contains(ambito)) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Ámbito inválido.");
            return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_incidencias_por_concepto_v1(
                 CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar)
                )::text
                """,actor,filtro,buscar,pag,size,ambito);
        }
        return ejecutar("""
            SELECT public.sp_fin_conciliacion_integral_v1(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),
              CAST(? AS integer),CAST(? AS integer)
            )::text
            """,actor,filtro,buscar,pag,size);
    }

    /** Anotaciones con registro de eventos, no corrige ni anula pagos. */
    @Transactional
    public JsonNode marcarRevisionConciliacion(Long actor,Long pago,
            monolithe.core_service.dto.MarcarConciliacionRequest req) {
        validarActor(actor);
        if(pago==null||pago<=0||req==null
                ||req.codigoIncidencia()==null||req.codigoIncidencia().length()>55
                ||req.estado()==null
                ||!java.util.Set.of("EN_REVISION","REVISADA").contains(req.estado())
                ||req.comentario()==null||req.comentario().trim().length()<10
                ||req.comentario().length()>500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                "Incidencia o comentario inválidos.");
        return ejecutar("""
            SELECT public.sp_fin_marcar_revision_conciliacion_v1(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar),
              CAST(? AS varchar),CAST(? AS varchar)
            )::text
            """,actor,pago,req.codigoIncidencia(),req.estado(),
                    req.comentario().trim());
    }

    /** Finanzas: pagos confirmados disponibles y historial auditable. */
    @Transactional(readOnly = true)
    public JsonNode listarImputacionesFinancieras(Long actor, Integer pagina, Integer tamano) {
        validarActor(actor);
        int page=pagina==null?1:pagina;
        int size=tamano==null?20:tamano;
        if(page<1||page>10000||size<1||size>100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginación de aplicaciones financieras inválida.");
        }
        return ejecutar("""
          SELECT public.sp_fin_imputaciones_v1(
            CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer)
          )::text
          """,actor,page,size);
    }

    /** Aplicación contable de pago ya CONFIRMADO, sin modificar cronogramas. */
    @Transactional
    public JsonNode aplicarPagoConfirmado(Long actor,
            monolithe.core_service.dto.AplicarPagoConfirmadoRequest req) {
        validarActor(actor);
        if(req==null||req.idSolicitud()==null
                ||req.idPago()==null||req.idPago()<=0
                ||req.tipo()==null||!java.util.Set.of("CUOTA","INICIAL").contains(req.tipo())
                ||req.monto()==null||req.monto().signum()<=0
                ||req.monto().scale()>2
                ||(req.tipo().equals("CUOTA")&&(req.idCuota()==null||req.idCuota()<=0))
                ||(req.tipo().equals("INICIAL")&&req.idCuota()!=null)
                ||(req.observaciones()!=null&&req.observaciones().length()>255)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Pago o destino de imputación inválidos.");
        }
        return ejecutar("""
          SELECT public.sp_fin_aplicar_pago_confirmado_v1(
            CAST(? AS bigint),CAST(? AS uuid),CAST(? AS bigint),
            CAST(? AS varchar),CAST(? AS bigint),CAST(? AS numeric),
            CAST(? AS varchar)
          )::text
          """,actor,req.idSolicitud(),req.idPago(),req.tipo(),
             req.idCuota(),req.monto(),req.observaciones());
    }

    /** Reversión de aplicación propia del 5.3.4, por una segunda persona. */
    @Transactional
    public JsonNode revertirAplicacionPago(Long actor, Long idAplicacion,
            monolithe.core_service.dto.RevertirAplicacionPagoRequest req) {
        validarActor(actor);
        if(idAplicacion==null||idAplicacion<=0||req==null
            ||req.motivo()==null||req.motivo().trim().length()<5
            ||req.motivo().length()>255) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El identificador y motivo de reversión son obligatorios.");
        }
        return ejecutar("""
          SELECT public.sp_fin_revertir_aplicacion_v1(
            CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar)
          )::text
          """,actor,idAplicacion,req.motivo().trim());
    }

    /** Revisión segregada de voucher de cuota. Aprobación confirma el pago
     * pero NO aplica abonos ni cambia pag_cuotas. Rechazo exige motivo.
     */
    @Transactional
    public JsonNode revisarVoucherCuota(Long actor, Long idVoucher,
            monolithe.core_service.dto.RevisarVoucherCuotaRequest req) {
        validarActor(actor);
        if(idVoucher==null||idVoucher<=0||req==null||req.aprobar()==null
                ||(req.observaciones()!=null&&req.observaciones().length()>500)
                ||(req.motivo()!=null&&req.motivo().length()>255)
                ||(!req.aprobar()&&(req.motivo()==null
                   ||req.motivo().trim().length()<5))
                ||(req.aprobar()&&req.motivo()!=null&&!req.motivo().isBlank())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La decisión o motivo de rechazo no es válido.");
        }
        if (req.aprobar() && req.idCuentaFinanciera()!=null) {
            if (req.idCuentaFinanciera()<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Cuenta inválida.");
            return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar)
                )::text
                """,actor,idVoucher,req.idCuentaFinanciera(),req.observaciones());
        }
        return ejecutar("""
            SELECT public.sp_finanzas_revisar_voucher_financiamiento_v2(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS boolean),
              CAST(? AS varchar),CAST(? AS varchar)
            )::text
            """,actor,idVoucher,req.aprobar(),req.motivo(),req.observaciones());
    }

    @Transactional(readOnly = true)
    public JsonNode cuotasVencidasFinanzas(Long actor,Integer pagina,Integer tamano) {
        validarActor(actor);
        int page=pagina==null?1:pagina;
        int size=tamano==null?15:tamano;
        if(page<1||page>10000||size<1||size>100)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Paginación inválida.");
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_cuotas_vencidas_v1(
              CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer)
            )::text
            """,actor,page,size);
    }

    /** Bandeja de comprobantes de cuotas: datos reales y archivos verificados. */
    @Transactional(readOnly = true)
    public JsonNode listarVouchersCuotas(Long actor, String estado,
            String busqueda, Integer pagina, Integer tamano) {
        return listarVouchersCuotas(actor,estado,busqueda,pagina,tamano,null);
    }

    @Transactional(readOnly = true)
    public JsonNode listarVouchersCuotas(Long actor, String estado,
            String busqueda, Integer pagina, Integer tamano, String destino) {
        validarActor(actor);
        String filtro = (estado == null || estado.isBlank()) ? "TODOS" : estado;
        int page = pagina == null ? 1 : pagina;
        int size = tamano == null ? 20 : tamano;
        if (!java.util.Set.of("TODOS", "PENDIENTE", "APROBADO", "RECHAZADO").contains(filtro)
                || page < 1 || page > 10000 || size < 1 || size > 100
                || (busqueda != null && busqueda.length() > 120)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de comprobantes inválidos.");
        }
        if (destino!=null) {
            if (!java.util.Set.of("TODOS","CUOTA","INICIAL","HISTORICO").contains(destino))
                throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Destino inválido.");
            return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(
                  CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),
                  CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar)
                )::text
                """,actor,filtro,busqueda,page,size,destino);
        }
        return ejecutar("""
                SELECT public.sp_finanzas_listar_vouchers_financiamiento_v2(
                  CAST(? AS bigint), CAST(? AS varchar),CAST(? AS varchar),
                  CAST(? AS integer),CAST(? AS integer)
                )::text
                """, actor, filtro, busqueda, page, size);
    }

    /** Ruta para un comprobante de CUOTAS, jamás de separaciones. */
    @Transactional(readOnly = true)
    public JsonNode obtenerRutaVoucherCuota(Long actor, Long idVoucher) {
        validarActor(actor);
        if (idVoucher == null || idVoucher <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de comprobante inválido.");
        }
        return ejecutar("""
                SELECT public.sp_finanzas_obtener_ruta_voucher_cuota_v1(
                  CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idVoucher);
    }

    @Transactional(readOnly=true)
    public JsonNode contextoSubsanacionSeparacion(Long actor,Long reserva,Long voucher) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_crm_contexto_subsanacion_sep_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint))::text",actor,reserva,voucher);
    }

    @Transactional
    public JsonNode subsanarAbonoSeparacion(Long actor,Long reserva,Long voucher,monolithe.core_service.dto.SubsanarAbonoSeparacionRequest req) {
        validarActor(actor);
        try {
            return ejecutar("SELECT public.sp_crm_subsanar_abono_sep_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS jsonb))::text",
                actor,reserva,voucher,jsonMapper.writeValueAsString(req));
        } catch(JacksonException ex) {throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Comprobante inválido.");}
    }

    @Transactional(readOnly=true)
    public JsonNode listarComprobantesSeparacion(Long actor,Long idReserva) {
        validarActor(actor);
        if(idReserva==null||idReserva<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Identificador de separación inválido.");
        return ejecutar("SELECT public.sp_crm_listar_comprobantes_separacion_v2(CAST(? AS bigint),CAST(? AS bigint))::text",actor,idReserva);
    }

    @Transactional(readOnly=true)
    public JsonNode obtenerRutaComprobanteSeparacion(Long actor,Long idReserva,Long idVoucher) {
        validarActor(actor);
        if(idReserva==null||idReserva<=0||idVoucher==null||idVoucher<=0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Identificador de comprobante inválido.");
        return ejecutar("SELECT public.sp_crm_obtener_comprobante_separacion_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint))::text",actor,idReserva,idVoucher);
    }

    /** Ruta validada de un comprobante, segun el alcance comercial de la reserva. */
    @Transactional(readOnly = true)
    public JsonNode obtenerRutaComprobanteSeparacion(Long actor, Long idReserva) {
        validarActor(actor);
        if (idReserva == null || idReserva <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de separacion invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_obtener_comprobante_separacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor, idReserva);
    }

    @Transactional
    public JsonNode observarVoucherPortal(Long actor,Long voucher,CancelarVentaPendienteRequest request) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_observar_voucher_portal_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,voucher,request.motivo().trim());
    }

    public JsonNode observarSeparacionIndividual(Long actor,Long voucher,CancelarVentaPendienteRequest request) {
        validarActor(actor);
        if(voucher==null||voucher<=0||request==null||request.motivo()==null||request.motivo().trim().length()<10||request.motivo().trim().length()>250)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Motivo de 10 a 250 caracteres requerido.");
        return ejecutar("SELECT public.sp_fin_observar_separacion_individual_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",actor,voucher,request.motivo().trim());
    }

    @Transactional
    public JsonNode revisarVoucherSeparacion(
            Long actor, Long idVoucher, RevisarVoucherSeparacionRequest request) {
        validarActor(actor);
        validarRevisionVoucher(idVoucher, request);
        if (Boolean.TRUE.equals(request.aprobar()) && request.idCuentaFinanciera()!=null) {
            if (request.idCuentaFinanciera()<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Cuenta inválida.");
            return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_confirmar_separacion_v1(
                    CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text)
                )::text
                """,actor,idVoucher,request.idCuentaFinanciera(),request.observaciones());
        }
        return ejecutar("""
                SELECT public.sp_finanzas_revisar_voucher_separacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS boolean),
                    CAST(? AS text),
                    CAST(? AS text)
                )::text
                """,
                actor, idVoucher, request.aprobar(), request.motivo(), request.observaciones());
    }

    private void validarRevisionVoucher(Long idVoucher, RevisarVoucherSeparacionRequest req) {
        if (idVoucher == null || idVoucher <= 0 || req == null || req.aprobar() == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Parametros de revision invalidos.");
        }
        if (Boolean.FALSE.equals(req.aprobar()) && (req.motivo() == null || req.motivo().trim().length() < 5)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Motivo de rechazo obligatorio (minimo 5 caracteres).");
        }
    }

    @Transactional(readOnly = true)
    public JsonNode obtenerRutaVoucher(Long actor, Long idVoucher) {
        validarActor(actor);
        if (idVoucher == null || idVoucher <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Identificador de voucher invalido.");
        }
        return ejecutar("""
                SELECT public.sp_finanzas_obtener_ruta_voucher_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor, idVoucher);
    }

    @Transactional
    public JsonNode cancelarVentaPendiente(
            Long actor,
            Long idVenta,
            CancelarVentaPendienteRequest request) {

        validarActor(actor);

        if (idVenta == null || idVenta <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de venta inválido.");
        }

        if (request == null
                || request.motivo() == null
                || request.motivo().trim().length() < 10
                || request.motivo().trim().length() > 250) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El motivo debe tener entre 10 y 250 caracteres.");
        }

        return ejecutar("""
                SELECT public.sp_crm_cancelar_venta_pendiente_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idVenta,
                request.motivo().trim());
    }

    @Transactional
    public JsonNode rechazarVentaPendienteFinanzas(
            Long actor,
            Long idVenta,
            CancelarVentaPendienteRequest request) {

        validarActor(actor);

        if (idVenta == null || idVenta <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de venta inválido.");
        }

        if (request == null
                || request.motivo() == null
                || request.motivo().trim().length() < 10
                || request.motivo().trim().length() > 250) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El motivo debe tener entre 10 y 250 caracteres.");
        }

        return ejecutar("""
                SELECT public.sp_fin_rechazar_venta_pendiente_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idVenta,
                request.motivo().trim());
    }

    /** Ficha personal y cambios auditados; la BD valida crm.view y cartera. */
    @Transactional(readOnly = true)
    public JsonNode datosPersonalesCrm(Long actor, Long idProspecto) {
        validarActor(actor);
        if (idProspecto==null || idProspecto<=0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Prospecto inválido.");
        return ejecutar("""
            SELECT public.sp_crm_datos_personales_edicion_v1(
                CAST(? AS bigint),CAST(? AS bigint)
            )::text
            """,actor,idProspecto);
    }

    /** Corrección personal: jamás sustituye los datos sin auditoría de identidad. */
    @Transactional
    public JsonNode corregirDatosPersonalesCrm(Long actor, Long idProspecto,
            JsonNode datos, String motivo) {
        validarActor(actor);
        if (idProspecto==null || idProspecto<=0 || datos==null || !datos.isObject()
                || datos.toString().length()>5000 || motivo==null
                || motivo.trim().length()<8 || motivo.trim().length()>500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos personales o motivo de corrección inválidos.");
        return ejecutar("""
            SELECT public.sp_crm_corregir_datos_personales_v1(
                CAST(? AS bigint),CAST(? AS bigint),
                CAST(? AS jsonb),CAST(? AS text)
            )::text
            """,actor,idProspecto,normalizarDatosPersonales(datos).toString(),motivo.trim());
    }

    private JsonNode normalizarDatosPersonales(JsonNode datos) {
        var copia = ((tools.jackson.databind.node.ObjectNode) datos).deepCopy();
        monolithe.core_service.validation.NombrePersona.normalizarCampos(copia);
        return copia;
    }

    /** Buscar CRM sin fecha global; filtros, proyecto y alcance siguen comprobados en PostgreSQL. */
    @Transactional(readOnly = true)
    public JsonNode buscarCarteraSinPeriodo(Long actor, String busqueda, String etapa,
            String origen, Long idAsesor, Boolean sinAsignar,
            String categoria, Integer pagina, Integer tamano, Long idProyecto) {
        validarActor(actor);
        int numero=pagina==null?1:pagina, cantidad=tamano==null?15:tamano;
        if (numero<1 || numero>100000 || cantidad<1 || cantidad>100
                || (idProyecto!=null && idProyecto<=0)
                || (idAsesor!=null && idAsesor<=0)
                || (busqueda!=null && busqueda.length()>120))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de CRM o paginación inválidos.");
        return ejecutar("""
                SELECT public.sp_crm_buscar_v7(
                  CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),
                  CAST(? AS varchar),CAST(? AS bigint),CAST(? AS boolean),
                  CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
                  CAST(? AS bigint),CAST(NULL AS timestamptz),CAST(NULL AS timestamptz)
                )::text
                """,actor,busqueda,etapa,origen,idAsesor,sinAsignar,
                categoria==null?"TODOS":categoria,numero,cantidad,idProyecto);
    }

    /** Listado unificado paginado, con alcance comercial por actor. */
    @Transactional(readOnly = true)
    public JsonNode listarOperaciones(
            Long actor, String tipo, String busqueda, Integer pagina, Integer tamano) {
        validarActor(actor);

        String filtroTipo = tipo == null ? ""
                : tipo.trim()
                        .toUpperCase(java.util.Locale.ROOT).replace('Ó', 'O');
        if (!filtroTipo.isEmpty() && !filtroTipo.equals("VENTA")
                && !filtroTipo.equals("SEPARACION")) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El tipo de operación debe ser VENTA o SEPARACION.");
        }

        String filtroBusqueda = busqueda == null ? ""
                : busqueda.trim()
                        .toLowerCase(java.util.Locale.ROOT);
        if (filtroBusqueda.length() > 120) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La búsqueda no puede superar los 120 caracteres.");
        }

        int paginaActual = pagina == null ? 1 : pagina;
        int tamanoActual = tamano == null ? 20 : tamano;
        if (paginaActual < 1 || paginaActual > 100000
                || tamanoActual < 1 || tamanoActual > 100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginación inválida. Tamaño permitido: 1 a 100.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_operaciones_v1(
                    CAST(? AS bigint),
                    CAST(? AS text),
                    CAST(? AS text),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor, filtroTipo, filtroBusqueda,
                paginaActual, tamanoActual);
    }

    @Transactional(readOnly=true)
    public JsonNode subsanacionesComerciales(Long actor,Long venta) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,venta);
    }

    @Transactional
    public JsonNode prepararSubsanacionComercial(Long actor,Long venta,java.util.UUID observacion,String nombre,String mime,Long tamano,String referencia,Long cuenta,java.time.LocalDate fecha) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v3(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS uuid),CAST(? AS varchar),
              CAST(? AS varchar),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS bigint),CAST(? AS date))::text
            """,actor,venta,observacion,nombre,mime,tamano,referencia,cuenta,fecha);
    }

    @Transactional
    public JsonNode confirmarSubsanacionComercial(Long actor,java.util.UUID carga) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_crm_confirmar_subsanacion_venta_v2(CAST(? AS bigint),CAST(? AS uuid))::text",actor,carga);
    }

    @Transactional(readOnly=true)
    public JsonNode situacionesComerciales(Long actor) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(CAST(? AS bigint))::text",actor);
    }

    /** Expediente de venta de solo lectura, con autorización por venta en PostgreSQL. */
    @Transactional(readOnly = true)
    public JsonNode detalleVenta(Long actor, Long idVenta) {
        validarActor(actor);
        if (idVenta == null || idVenta <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de venta invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_detalle_venta_v1(
                    CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idVenta);
    }

    /** Saldo financiero por venta, basado en aplicaciones CUOTA confirmadas.
     * No confunde inicial, reserva, pagos pendientes ni vouchers no conciliados.
     */
    @Transactional(readOnly = true)
    public JsonNode saldoVenta(Long actor, Long idVenta) {
        validarActor(actor);
        if (idVenta == null || idVenta <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de venta invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_saldo_venta_v1(
                    CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idVenta);
    }

    /** Agregado del saldo de un cliente titular, limitado a la cartera del JWT. */
    @Transactional(readOnly = true)
    public JsonNode saldoCliente(Long actor, Long idCliente) {
        validarActor(actor);
        if (idCliente == null || idCliente <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de cliente invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_saldo_cliente_v1(
                    CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idCliente);
    }

    /** Cronograma financiero: cuotas reales o proyección expresamente identificada. */
    @Transactional(readOnly = true)
    public JsonNode cronogramaVenta(Long actor, Long idVenta) {
        validarActor(actor);
        if (idVenta==null || idVenta<=0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Venta inválida.");
        return ejecutar("""
            SELECT public.sp_crm_cronograma_venta_v4(
              CAST(? AS bigint),CAST(? AS bigint)
            )::text
            """,actor,idVenta);
    }

    /** Políticas financieras versionadas: acceso de lectura exclusivamente para Gerencia. */
    @Transactional(readOnly = true)
    public JsonNode consultarPoliticasFinanciamiento(Long actor) {
        validarActor(actor);
        return ejecutar("""
            SELECT public.sp_fin_consultar_politicas_v1(CAST(? AS bigint))::text
            """, actor);
    }

    @Transactional
    public JsonNode cambiarInteresOperacion(Long actor, Long prospecto, Long anterior, Long nuevo, String motivo) {
        validarActor(actor);
        if (prospecto == null || prospecto <= 0 || anterior == null || anterior <= 0
                || nuevo == null || nuevo <= 0 || anterior.equals(nuevo)
                || motivo == null || motivo.trim().length() < 5 || motivo.trim().length() > 500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Seleccione los proyectos e indique el motivo del cambio.");
        return ejecutar("""
            SELECT public.sp_crm_cambiar_interes_operacion_v1(
                CAST(? AS bigint), CAST(? AS bigint), CAST(? AS bigint),
                CAST(? AS bigint), CAST(? AS text))::text
            """, actor, prospecto, anterior, nuevo, motivo.trim());
    }

    @Transactional
    public JsonNode registrarInteresRecompra(Long actor, Long prospecto, Long proyecto) {
        validarActor(actor);
        if (prospecto == null || prospecto <= 0 || proyecto == null || proyecto <= 0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Seleccione cliente y proyecto válidos.");
        return ejecutar("""
            SELECT public.sp_crm_registrar_interes_recompra_v1(
                CAST(? AS bigint), CAST(? AS bigint), CAST(? AS bigint))::text
            """, actor, prospecto, proyecto);
    }

    @Transactional(readOnly = true)
    public JsonNode etapasComercialesOperacion(Long actor, Long prospecto, Long proyecto, boolean incluirReservas) {
        validarActor(actor);
        if (prospecto == null || prospecto <= 0 || proyecto == null || proyecto <= 0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Seleccione cliente y proyecto válidos.");
        return ejecutar("""
            SELECT public.sp_crm_etapas_operacion_v1(
                CAST(? AS bigint), CAST(? AS bigint), CAST(? AS bigint), CAST(? AS boolean))::text
            """, actor, prospecto, proyecto, incluirReservas);
    }

    /** Condiciones contractuales vigentes o congeladas por reserva del comprador. */
    @Transactional(readOnly = true)
    public JsonNode condicionesVentaFinanciada(Long actor,Long idProspecto,Long idLote) {
        validarActor(actor);
        if (idProspecto==null || idProspecto<=0 || idLote==null || idLote<=0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Seleccione prospecto y lote válidos.");
        }
        return ejecutar("""
            SELECT public.sp_fin_terminos_operacion_v1(
                CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint)
            )::text
            """,actor,idProspecto,idLote);
    }

    /** Cartera financiera real: planes y cuotas con el motor de saldos del Portal Cliente. */
    @Transactional(readOnly = true)
    public JsonNode carteraFinancieraReal(Long actor, String vista, String busqueda,
            Integer pagina, Integer tamano, String desde, String hastaExclusivo,
            String proyecto, String lote, String estado,
            String fechaTablaDesde, String fechaTablaHasta) {
        validarActor(actor);
        String modo = vista == null ? "PLANES" : vista.trim().toUpperCase(java.util.Locale.ROOT);
        String texto = busqueda == null ? "" : busqueda.trim();
        int page = pagina == null ? 1 : pagina;
        int size = tamano == null ? 20 : tamano;
        if (!java.util.Set.of("PLANES","CUOTAS").contains(modo)
                || texto.length()>120 || page<1 || page>100000
                || size<1 || size>100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros de cartera inválidos.");
        }
        // ISO-8601 con zona horaria explícita: el filtro representa fecha de venta en Perú.
        java.time.OffsetDateTime inicio;
        java.time.OffsetDateTime fin;
        try {
            inicio = java.time.OffsetDateTime.parse(desde);
            fin = java.time.OffsetDateTime.parse(hastaExclusivo);
        } catch (java.time.format.DateTimeParseException | NullPointerException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El período debe incluir fechas ISO-8601 válidas.",ex);
        }
        if (!inicio.isBefore(fin) || fin.toInstant().isAfter(inicio.plusYears(15).toInstant())) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Rango de fechas inválido.");
        }
        String filtroProyecto = proyecto == null ? "" : proyecto.trim();
        String filtroLote = lote == null ? "" : lote.trim();
        String filtroEstado = estado == null ? "" : estado.trim().toUpperCase(java.util.Locale.ROOT);
        if (filtroProyecto.length() > 160 || filtroLote.length() > 100
                || !java.util.Set.of("", "ACTIVO", "COMPLETADO", "PENDIENTE_FIRMA", "ANULADO")
                        .contains(filtroEstado)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros de tabla inválidos.");
        }
        java.time.LocalDate tablaDesde;
        java.time.LocalDate tablaHasta;
        try {
            tablaDesde = fechaTablaDesde == null || fechaTablaDesde.isBlank()
                    ? null : java.time.LocalDate.parse(fechaTablaDesde);
            tablaHasta = fechaTablaHasta == null || fechaTablaHasta.isBlank()
                    ? null : java.time.LocalDate.parse(fechaTablaHasta);
        } catch (java.time.format.DateTimeParseException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Las fechas de la tabla deben tener formato AAAA-MM-DD.",ex);
        }
        if (tablaDesde != null && tablaHasta != null && tablaDesde.isAfter(tablaHasta)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La fecha desde no puede ser posterior a la fecha hasta.");
        }
        return ejecutar("""
            SELECT public.sp_fin_cartera_backoffice_v3(
              CAST(? AS bigint),CAST(? AS text),CAST(? AS text),
              CAST(? AS integer),CAST(? AS integer),
              CAST(? AS timestamptz),CAST(? AS timestamptz),
              CAST(? AS text),CAST(? AS text),CAST(? AS text),
              CAST(? AS date),CAST(? AS date)
            )::text
            """,actor,modo,texto,page,size,desde,hastaExclusivo,
                filtroProyecto,filtroLote,filtroEstado,tablaDesde,tablaHasta);
    }

    /** Pagos y comprobantes efectivamente registrados; nunca datos de demostración. */
    /** Revisión de soporte sin confirmar ningún pago. */
    @Transactional
    public JsonNode revisarComprobanteVenta(
            Long actor,Long venta,Long comprobante,Boolean aprobar,String motivo) {
        validarActor(actor);
        if (venta==null||venta<=0||comprobante==null||comprobante<=0||aprobar==null
                || (motivo!=null&&motivo.length()>500)
                || (aprobar && motivo!=null && !motivo.isBlank())
                || (!aprobar && (motivo==null || motivo.trim().length()<10))) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Decisión o motivo de comprobante inválido.");
        }
        return ejecutar("""
                SELECT public.sp_fin_revisar_comprobante_venta_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
                  CAST(? AS boolean),CAST(? AS varchar))::text
                """,actor,venta,comprobante,aprobar,motivo);
    }

    /** Comprobantes de venta, exclusivamente al área financiera. */
    @Transactional(readOnly = true)
    public JsonNode rutaComprobanteVentaFinanzas(
            Long actor,Long venta,Long comprobante) {
        validarActor(actor);
        if(venta==null||venta<=0||comprobante==null||comprobante<=0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Referencia de comprobante inválida.");
        return ejecutar("""
                SELECT public.sp_fin_venta_autorizar_lectura_comprobante_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint))::text
                """,actor,venta,comprobante);
    }

    /** Solo permite confirmar dinero sobre evidencia documental ya aprobada. */
    @Transactional
    public JsonNode conciliarCobroVenta(
            Long actor,Long venta,Long cuenta,java.time.LocalDate fecha,
            String referencia,String observaciones) {
        validarActor(actor);
        if(venta==null||venta<=0||cuenta==null||cuenta<=0||fecha==null
          || (referencia!=null&&referencia.length()>100)
          || (observaciones!=null&&observaciones.length()>300)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Cuenta, fecha o referencia de conciliación inválida.");
        }
        return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_confirmar_cobro_venta_v2(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
                  CAST(? AS date),CAST(? AS varchar),CAST(? AS varchar))::text
                """,actor,venta,cuenta,fecha,referencia,observaciones);
    }

    /** Solo Gerencia con finance.edit puede crear una cuenta bancaria receptora. */
    @Transactional
    public JsonNode crearCuentaReceptora(
            Long actor,monolithe.core_service.dto.CrearCuentaReceptoraRequest req) {
        validarActor(actor);
        if(req==null) throw new ResponseStatusException(
                HttpStatus.BAD_REQUEST,"Indique los datos bancarios verificados.");
        return ejecutar("""
                SELECT public.sp_fin_crear_cuenta_receptora_v1(
                  CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),
                  CAST(? AS varchar),CAST(? AS varchar),CAST(? AS varchar),
                  CAST(? AS varchar))::text
                """,actor,req.nombre(),req.banco(),req.titular(),
                req.numeroCuenta(),req.cci(),req.moneda());
    }

    /** Cajas y billeteras reales con el mismo control de Gerencia y auditoría. */
    @Transactional
    public JsonNode crearCuentaNoBancaria(Long actor,monolithe.core_service.dto.CrearCuentaNoBancariaRequest req) {
        validarActor(actor);
        if(req==null) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Indique los datos de la cuenta.");
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(
             CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS varchar),
             CAST(? AS varchar),CAST(? AS varchar),CAST(? AS varchar))::text
            """,actor,req.tipo(),req.nombre(),req.entidad(),req.titular(),req.numero(),req.moneda());
    }

    @Transactional(readOnly = true)
    public JsonNode cuentasReceptorasVenta(Long actor) {
        validarActor(actor);
        return ejecutar("""
                SELECT public.sp_fin_cuentas_venta_receptoras_v1(CAST(? AS bigint))::text
                """,actor);
    }

    @Transactional(readOnly=true)
    public JsonNode reservasVencidasParaRevision(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long proyecto,Long cuenta) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v4(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint),CAST(? AS bigint))::text",actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,proyecto,cuenta);
    }
    @Transactional(readOnly=true)
    public JsonNode cuotasVencidasFinanzas(Long actor,Integer pagina,Integer tamano,String busqueda,Long proyecto,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long cuenta) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_cuotas_vencidas_v2(CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint))::text",actor,pagina,tamano,busqueda,proyecto,metodo==null?"TODOS":metodo,desde,hasta,cuenta);
    }

    @Transactional(readOnly=true)
    public JsonNode cuentasReceptorasComercial(Long actor) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_crm_cuentas_receptoras_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional(readOnly=true)
    public JsonNode listarVouchersCuotas(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String destino,Long proyecto,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long cuenta) {
        validarActor(actor);
        validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("""
          SELECT sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint))::text
          """,actor,estado,busqueda,pagina,tamano,destino==null?"TODOS":destino,proyecto,metodo==null?"TODOS":metodo,desde,hasta,cuenta);
    }
    private void validarFiltrosCuenta(String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long cuenta){
        if((cuenta!=null&&cuenta<=0)||(desde!=null&&hasta!=null&&desde.isAfter(hasta))||(metodo!=null&&!java.util.Set.of("TODOS","TRANSFERENCIA","DEPOSITO","YAPE_PLIN","EFECTIVO","OTRO").contains(metodo)))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros de cuenta, método o fechas inválidos.");
    }
    @Transactional(readOnly=true)
    public JsonNode listarVouchersSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long proyecto,Long cuenta) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint),CAST(? AS bigint))::text",actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,proyecto,cuenta);
    }
    @Transactional(readOnly=true)
    public JsonNode listarConciliacionesSeparacion(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long proyecto,Long cuenta) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v3(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint),CAST(? AS bigint))::text",actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,proyecto,cuenta);
    }
    @Transactional(readOnly=true)
    public JsonNode listarCobrosVentaPendientes(Long actor,String busqueda,Integer pagina,Integer tamano,Long proyecto,String tipo,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long cuenta) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v2(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint))::text",actor,busqueda,pagina,tamano,proyecto,tipo==null?"TODOS":tipo,metodo==null?"TODOS":metodo,desde,hasta,cuenta);
    }
    @Transactional(readOnly=true)
    public JsonNode listarCobrosVentaPendientes(Long actor,String busqueda,Integer pagina,Integer tamano,Long proyecto,String tipo,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long cuenta,String vista) {
        validarActor(actor);validarFiltrosCuenta(metodo,desde,hasta,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v3(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint),CAST(? AS text))::text",actor,busqueda,pagina,tamano,proyecto,tipo==null?"TODOS":tipo,metodo==null?"TODOS":metodo,desde,hasta,cuenta,vista==null?"TODOS":vista);
    }
    @Transactional(readOnly=true)
    public JsonNode historialCobros(Long actor,String busqueda,String concepto,String estado,String desde,String hasta,String proyecto,String moneda,Integer pagina,Integer tamano,String metodo,Long cuenta) {
        validarActor(actor);
        java.time.LocalDate inicio,fin;
        try {inicio=desde==null||desde.isBlank()?null:java.time.LocalDate.parse(desde);fin=hasta==null||hasta.isBlank()?null:java.time.LocalDate.parse(hasta);}
        catch(java.time.format.DateTimeParseException e){throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Fecha inválida.");}
        validarFiltrosCuenta(metodo,inicio,fin,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_historial_cobros_v2(CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS date),CAST(? AS date),CAST(? AS text),CAST(? AS text),CAST(? AS integer),CAST(? AS integer),CAST(? AS text),CAST(? AS bigint))::text",actor,busqueda==null?"":busqueda.trim(),concepto,estado,inicio,fin,proyecto==null?"":proyecto,moneda,pagina,tamano,metodo==null?"TODOS":metodo,cuenta);
    }

    @Transactional(readOnly=true)
    public JsonNode historialFinanciero(Long actor,String busqueda,String concepto,String estado,String desde,String hasta,String proyecto,String moneda,Integer pagina,Integer tamano,String metodo,Long cuenta,String direccion,boolean periodo) {
        validarActor(actor);
        java.time.LocalDate inicio,fin;
        try {inicio=desde==null||desde.isBlank()?null:java.time.LocalDate.parse(desde);fin=hasta==null||hasta.isBlank()?null:java.time.LocalDate.parse(hasta);}
        catch(java.time.format.DateTimeParseException e){throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Fecha inválida.");}
        validarFiltrosCuenta(metodo,inicio,fin,cuenta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_historial_financiero_v4(CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text),CAST(? AS date),CAST(? AS date),CAST(? AS text),CAST(? AS text),CAST(? AS integer),CAST(? AS integer),CAST(? AS text),CAST(? AS bigint),CAST(? AS text),CAST(? AS boolean))::text",actor,busqueda==null?"":busqueda.trim(),concepto,estado,inicio,fin,proyecto==null?"":proyecto,moneda,pagina,tamano,metodo==null?"TODOS":metodo,cuenta,direccion,periodo);
    }

    @Transactional(readOnly = true)
    public JsonNode listarCambiosReserva(Long actor,Long prospecto) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_crm_listar_cambios_reserva_v2(CAST(? AS bigint),CAST(? AS bigint))::text",actor,prospecto);
    }
    @Transactional
    public JsonNode solicitarCambioReserva(Long actor,monolithe.core_service.dto.CambioReservaRequest req) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_crm_solicitar_cambio_reserva_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS jsonb))::text",actor,req.idProspecto(),req.idReserva(),req.idLote(),req.motivo(),req.preparacionVenta()==null?null:req.preparacionVenta().toString());
    }
    @Transactional
    public JsonNode decidirCambioReserva(Long actor,Long solicitud,monolithe.core_service.dto.DecisionCambioReservaRequest req) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_crm_decidir_cambio_reserva_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text))::text",actor,solicitud,req.aprobar(),req.motivo());
    }
    @Transactional(readOnly = true)
    public JsonNode lecturasAvisos(Long actor) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_backoffice_avisos_lecturas_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional
    public JsonNode marcarLecturasAvisos(Long actor,java.util.List<String> ids) {
        validarActor(actor);
        if(ids==null||ids.size()>500||ids.stream().anyMatch(id->id==null||!id.matches("[A-Za-z0-9_:-]{1,150}")))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Identificadores de avisos inválidos.");
        return ejecutar("SELECT public.sp_backoffice_avisos_marcar_v1(CAST(? AS bigint),CAST(? AS jsonb))::text",actor,
                new tools.jackson.databind.json.JsonMapper().writeValueAsString(ids));
    }

    @Transactional(readOnly = true)
    public JsonNode avisosComerciales(Long actor) {
        validarActor(actor);
        return ejecutar("SELECT public.sp_crm_avisos_comerciales_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional(readOnly = true)
    public JsonNode reservasVencidasParaRevision(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v1(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta);
    }

    @Transactional(readOnly = true)
    public JsonNode reservasVencidasParaRevision(Long actor,String estado,String busqueda,Integer pagina,Integer tamano,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta,Long idProyecto) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v3(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS varchar),CAST(? AS date),CAST(? AS date),CAST(? AS bigint)
            )::text
            """,actor,estado,busqueda,pagina,tamano,metodo==null?"TODOS":metodo,desde,hasta,idProyecto);
    }

    @Transactional(readOnly = true)
    public JsonNode reservasVencidasParaRevision(Long actor) {
        validarActor(actor);
        return ejecutar("""
                SELECT public.sp_fin_reservas_vencidas_revision_v1(CAST(? AS bigint))::text
                """,actor);
    }

    @Transactional
    public JsonNode prepararEvidenciaObservacion(Long actor,Long venta,monolithe.core_service.dto.PrepararEvidenciaObservacionRequest req) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_preparar_evidencia_observacion_v1(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
              CAST(? AS varchar),CAST(? AS varchar),CAST(? AS bigint))::text
            """,actor,venta,req.idComprobante(),req.idDesglose(),req.nombreArchivo(),req.tipoMime(),req.tamanioBytes());
    }
    @Transactional
    public JsonNode observarCobroVenta(Long actor,Long venta,monolithe.core_service.dto.ObservarCobroVentaRequest req) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_observar_cobro_venta_v1(
              CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar),CAST(? AS uuid))::text
            """,actor,venta,req.idComprobante(),req.idDesglose(),req.motivo(),req.idCarga());
    }
    @Transactional(readOnly=true)
    public JsonNode observacionesVenta(Long actor,Long venta) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_listar_observaciones_venta_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,venta);
    }
    @Transactional(readOnly=true)
    public JsonNode rutaEvidenciaObservacion(Long actor,Long venta,java.util.UUID observacion) {
        validarActor(actor);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_leer_evidencia_observacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS uuid))::text",actor,venta,observacion);
    }

    /** Solicitud de carga asociada a una venta formalizada sin comprobante. */
    @Transactional
    public JsonNode prepararSubsanacionVenta(Long actor,Long venta,
            monolithe.core_service.dto.PrepararSubsanacionVentaRequest req) {
        validarActor(actor);
        if(venta==null||venta<=0||req==null||req.tamanioBytes()==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos de subsanación incompletos.");
        return ejecutar("""
                SELECT public.sp_fin_preparar_subsanacion_venta_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar),
                  CAST(? AS varchar),CAST(? AS bigint))::text
                """,actor,venta,req.nombreArchivo(),req.tipoMime(),req.tamanioBytes());
    }

    /** Confirma el registro únicamente si Storage contiene el objeto autorizado. */
    @Transactional
    public JsonNode confirmarSubsanacionVenta(Long actor,java.util.UUID idCarga) {
        validarActor(actor);
        if(idCarga==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Carga inválida.");
        return ejecutar("""
                SELECT public.sp_fin_confirmar_subsanacion_venta_v1(
                  CAST(? AS bigint),CAST(? AS uuid))::text
                """,actor,idCarga);
    }

    /** No acredita dinero ni altera la contabilidad; acceso restringido. */
    /** Gerencia puede reiniciar revisiones no conciliadas conservando auditoría. */
    @Transactional
    public JsonNode reiniciarDesgloseVenta(Long actor,Long venta,String motivo) {
        validarActor(actor);
        if(venta==null||venta<=0||motivo==null||motivo.trim().length()<10
            ||motivo.length()>500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Indique venta y motivo verificable de 10 a 500 caracteres.");
        return ejecutar("""
                SELECT public.sp_fin_reiniciar_desglose_venta_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS varchar))::text
                """,actor,venta,motivo.trim());
    }

    /** Distribuye el importe pendiente entre todos los comprobantes de una venta. */
    @Transactional
    public JsonNode configurarDesgloseVenta(Long actor,Long idVenta,
            monolithe.core_service.dto.ConfigurarDesgloseVentaRequest req) {
        validarActor(actor);
        if(idVenta==null||idVenta<=0||req==null||req.items()==null
                ||!req.items().isArray()||req.items().size()<2||req.items().size()>8)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El desglose debe incluir de 2 a 8 comprobantes.");
        return ejecutar("""
                SELECT public.sp_fin_configurar_desglose_venta_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS jsonb))::text
                """,actor,idVenta,req.items().toString());
    }

    /** La evidencia revisada aún no constituye un abono confirmado. */
    @Transactional
    public JsonNode revisarDesgloseVenta(Long actor,Long idDesglose,
            monolithe.core_service.dto.RevisarComprobanteVentaRequest req) {
        validarActor(actor);
        if(idDesglose==null||idDesglose<=0||req==null||req.aprobar()==null
          ||(req.motivo()!=null&&req.motivo().length()>500)
          ||(req.aprobar()&&req.motivo()!=null&&!req.motivo().isBlank())
          ||(!req.aprobar()&&(req.motivo()==null||req.motivo().trim().length()<10)))
          throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                  "Decisión o motivo del soporte inválidos.");
        return ejecutar("""
                SELECT public.sp_fin_revisar_desglose_venta_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS boolean),
                  CAST(? AS varchar))::text
                """,actor,idDesglose,req.aprobar(),req.motivo());
    }

    /** Un pago físico, voucher y movimiento por cada documento validado. */
    @Transactional
    public JsonNode conciliarDesgloseVenta(Long actor,Long idDesglose,
            monolithe.core_service.dto.ConciliarDesgloseVentaRequest req) {
        validarActor(actor);
        if(idDesglose==null||idDesglose<=0||req==null||req.idCuentaFinanciera()==null
          ||req.idCuentaFinanciera()<=0||req.fechaOperacion()==null
          ||(req.observaciones()!=null&&req.observaciones().length()>300))
          throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                  "Cuenta y fecha de conciliación inválidas.");
        return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_confirmar_desglose_venta_v2(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),
                  CAST(? AS date),CAST(? AS varchar))::text
                """,actor,idDesglose,req.idCuentaFinanciera(),req.fechaOperacion(),
                   req.observaciones());
    }

    /** Planificación multílote: valida comprador, lote y modalidad, pero no crea contratos. */
    @Transactional
    public JsonNode crearOperacionAgrupada(
            Long actor,monolithe.core_service.dto.CrearOperacionAgrupadaRequest req) {
        validarActor(actor);
        if(req==null||req.idProspecto()==null||req.idProspecto()<=0
          ||req.lotes()==null||!req.lotes().isArray()
          ||req.lotes().size()<2||req.lotes().size()>20
          ||(req.observaciones()!=null&&req.observaciones().length()>500))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La negociación debe contener entre 2 y 20 lotes con sus modalidades.");
        return ejecutar("""
                SELECT public.sp_crm_crear_operacion_agrupada_v1(
                  CAST(? AS bigint),CAST(? AS bigint),
                  CAST(? AS jsonb),CAST(? AS varchar))::text
                """,actor,req.idProspecto(),req.lotes().toString(),req.observaciones());
    }

    /** Vista resumida y paginada con comprador único y contratos por cada lote. */
    @Transactional(readOnly = true)
    public JsonNode listarOperacionesAgrupadas(Long actor,Integer pagina,Integer tamano) {
        validarActor(actor);
        final int p=pagina==null?1:pagina;
        final int t=tamano==null?20:tamano;
        if(p<1||p>10000||t<1||t>50)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginación de adquisiciones agrupadas inválida.");
        return ejecutar("""
                SELECT public.sp_crm_listar_operaciones_agrupadas_v1(
                  CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer))::text
                """,actor,p,t);
    }

    /** Vincula solamente ventas del mismo cliente, lote y modalidad. */
    @Transactional
    public JsonNode vincularVentaAgrupada(Long actor,Long idOperacion,Long idVenta) {
        validarActor(actor);
        if(idOperacion==null||idOperacion<=0||idVenta==null||idVenta<=0)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Operación agrupada o venta inválida.");
        return ejecutar("""
                SELECT public.sp_crm_vincular_venta_operacion_agrupada_v1(
                  CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint))::text
                """,actor,idOperacion,idVenta);
    }

    @Transactional(readOnly = true)
    public JsonNode listarCobrosVentaPendientes(Long actor,String busqueda,Integer pagina,Integer tamano,Long idProyecto,String tipoAbono,String metodo,java.time.LocalDate desde,java.time.LocalDate hasta) {
        validarActor(actor);
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v1(
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),
              CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS date),CAST(? AS date)
            )::text
            """,actor,busqueda,pagina==null?1:pagina,tamano==null?20:tamano,idProyecto,tipoAbono==null?"TODOS":tipoAbono,metodo==null?"TODOS":metodo,desde,hasta);
    }

    @Transactional(readOnly = true)
    public JsonNode listarCobrosVentaPendientes(
            Long actor,String busqueda,Integer pagina,Integer tamano) {
        validarActor(actor);
        final int p = pagina == null ? 1 : pagina;
        final int t = tamano == null ? 20 : tamano;
        if (p < 1 || p > 10000 || t < 1 || t > 100
                || (busqueda != null && busqueda.length() > 120)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de cobros de ventas inválidos.");
        }
        return ejecutar("""
                SELECT sgi_finanzas_privado.sp_fin_ventas_cobros_con_observacion_v1(
                    CAST(? AS bigint),CAST(? AS varchar),
                    CAST(? AS integer),CAST(? AS integer)
                )::text
                """,actor,busqueda,p,t);
    }

    @Transactional(readOnly = true)
    public JsonNode movimientosFinancierosReales(Long actor, String busqueda,
            Integer pagina, Integer tamano) {
        validarActor(actor);
        String texto = busqueda == null ? "" : busqueda.trim();
        int page = pagina == null ? 1 : pagina;
        int size = tamano == null ? 20 : tamano;
        if (texto.length()>120 || page<1 || page>100000 || size<1 || size>100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros de movimientos inválidos.");
        }
        return ejecutar("""
            SELECT public.sp_fin_movimientos_backoffice_v1(
              CAST(? AS bigint),CAST(? AS text),
              CAST(? AS integer),CAST(? AS integer)
            )::text
            """,actor,texto,page,size);
    }


    /** Historial de cobros: sólo lectura, filtros y resumen en el mismo universo de datos. */
    @Transactional(readOnly = true)
    public JsonNode historialCobros(Long actor,String busqueda,String concepto,String estado,
            String desde,String hasta,String proyecto,String moneda,Integer pagina,Integer tamano) {
        validarActor(actor);
        String texto=busqueda==null?"":busqueda.trim(), pr=proyecto==null?"":proyecto.trim();
        int page=pagina==null?1:pagina,size=tamano==null?20:tamano;
        java.time.LocalDate inicio,fin;
        try {
            inicio=desde==null||desde.isBlank()?null:java.time.LocalDate.parse(desde);
            fin=hasta==null||hasta.isBlank()?null:java.time.LocalDate.parse(hasta);
        } catch(java.time.format.DateTimeParseException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Fecha de cobro inválida.");
        }
        if(texto.length()>120||pr.length()>200||page<1||page>100000||size<1||size>100
            ||concepto==null||!java.util.Set.of("TODOS","SEPARACION","INICIAL","CUOTA","CONTADO","FINANCIAMIENTO","VENTA","OTRO").contains(concepto)
            ||estado==null||!java.util.Set.of("TODOS","CONFIRMADO","REGISTRADO","ANULADO").contains(estado)
            ||moneda==null||!moneda.matches("[A-Z]{3}")||(inicio!=null&&fin!=null&&inicio.isAfter(fin))) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros del historial inválidos.");
        }
        // El rol JDBC no tiene acceso directo a las cargas ni a las funciones auxiliares.
        // El procedimiento valida finance.view y conserva los privilegios mínimos.
        return ejecutar("""
            SELECT sgi_finanzas_privado.sp_fin_historial_cobros_v1(
              CAST(? AS bigint),CAST(? AS text),CAST(? AS text),CAST(? AS text),
              CAST(? AS date),CAST(? AS date),CAST(? AS text),CAST(? AS text),
              CAST(? AS integer),CAST(? AS integer)
            )::text
            """,actor,texto,concepto,estado,inicio==null?null:inicio.toString(),fin==null?null:fin.toString(),pr,moneda,page,size);
    }

    /** Alertas próximas y vencidas verificadas, limitadas a la cartera del JWT. */
    @Transactional(readOnly = true)
    public JsonNode alertasCuotas(Long actor, String tipo, Integer pagina, Integer tamano) {
        validarActor(actor);
        String filtro = tipo == null || tipo.isBlank() ? "TODAS" : tipo;
        int page = pagina == null ? 1 : pagina;
        int size = tamano == null ? 20 : tamano;
        if (!java.util.Set.of("TODAS", "CUOTA_PROXIMA", "CUOTA_VENCIDA").contains(filtro)
                || page < 1 || page > 10000 || size < 1 || size > 100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Filtros de alertas o paginacion invalidos.");
        }
        return ejecutar("""
            SELECT public.sp_fin_alertas_cuotas_v1(
              CAST(? AS bigint), CAST(? AS varchar),
              CAST(? AS integer), CAST(? AS integer)
            )::text
            """, actor, filtro, page, size);
    }

    /** Posible causal resolutoria: sólo consulta y revisión jurídica.
     * Tres cuotas numeradas consecutivamente, vencidas y con saldo confirmado.
     */
    @Transactional(readOnly = true)
    public JsonNode revisarTresCuotasConsecutivas(Long actor, Integer pagina, Integer tamano) {
        validarActor(actor);
        int page=pagina==null?1:pagina;
        int size=tamano==null?20:tamano;
        if(page<1||page>10000||size<1||size>100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginacion de revision contractual invalida.");
        }
        return ejecutar("""
            SELECT public.sp_fin_alertas_resolutoria_v1(
                CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer)
            )::text
            """,actor,page,size);
    }

    /** Solo preparación de notificaciones internas PORTAL, nunca email/SMS.
     * Se invoca explícitamente con autoridad de aprobación financiera.
     */
    @Transactional
    public JsonNode prepararAvisosCuotasPortal(Long actor, Integer limite) {
        validarActor(actor);
        int cantidad = limite == null ? 100 : limite;
        if (cantidad < 1 || cantidad > 500) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Limite de avisos invalido.");
        }
        return ejecutar("""
            SELECT public.sp_fin_preparar_avisos_portal_v1(
              CAST(? AS bigint), CAST(? AS integer)
            )::text
            """, actor, cantidad);
    }

    /** Metadatos de Storage: nunca devuelve una ruta sin comprobar la venta y el archivo. */
    @Transactional(readOnly = true)
    public JsonNode rutaComprobanteVenta(Long actor, Long idVenta, Long idComprobante) {
        validarActor(actor);
        if (idVenta == null || idVenta <= 0 || idComprobante == null || idComprobante <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Identificador de comprobante invalido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_autorizar_lectura_comprobante_venta_v1(
                    CAST(? AS bigint), CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idVenta, idComprobante);
    }

    /** La BD vuelve a validar sales.export y limita los registros al actor. */
    @Transactional(readOnly = true)
    public JsonNode listarSeparacionesParaExportacion(
            Long actor, Integer pagina, Integer tamano) {
        validarActor(actor);
        int numero = pagina == null ? 1 : pagina;
        int cantidad = tamano == null ? 100 : tamano;
        if (numero < 1 || numero > 100000 || cantidad < 1 || cantidad > 100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginacion de exportacion invalida.");
        }
        return ejecutar("""
                SELECT public.sp_crm_exportar_separaciones_v1(
                    CAST(? AS bigint),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor, numero, cantidad);
    }

    /** Exportación de ventas: sales.view + sales.export y alcance de cartera en la BD. */
    @Transactional(readOnly = true)
    public JsonNode listarVentasParaExportacion(
            Long actor, Integer pagina, Integer tamano) {
        validarActor(actor);
        int numero = pagina == null ? 1 : pagina;
        int cantidad = tamano == null ? 100 : tamano;
        if (numero < 1 || numero > 100000 || cantidad < 1 || cantidad > 100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginación de exportación inválida.");
        }
        return ejecutar("""
                SELECT public.sp_crm_exportar_ventas_v1(
                    CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer)
                )::text
                """, actor, numero, cantidad);
    }

    @Transactional
    public JsonNode registrarEvidenciaContrato(
            Long actor,
            Long idContrato,
            RegistrarEvidenciaContratoRequest request) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        if (request == null
                || request.claveArchivo() == null
                || request.claveArchivo().isBlank()
                || request.nombreOriginal() == null
                || request.nombreOriginal().isBlank()) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Los datos del documento son obligatorios.");
        }

        return ejecutar("""
                SELECT public.sp_crm_registrar_evidencia_contrato_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idContrato,
                request.claveArchivo().trim(),
                request.nombreOriginal().trim());
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarCargaContrato(
            Long actor,
            Long idContrato) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_carga_contrato_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato);
    }

    @Transactional
    public JsonNode eliminarEvidenciaAnulacion(Long actor,Long idSolicitud,Long idEvidencia,boolean confirmar) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0||idEvidencia==null||idEvidencia<=0)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Expediente o evidencia inválida.");
        return ejecutar("SELECT public.sp_crm_eliminar_evidencia_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS boolean))::text",actor,idSolicitud,idEvidencia,confirmar);
    }

    @Transactional
    public JsonNode registrarEvidenciaLegal(
            Long actor,
            Long idSolicitud,
            String tipoDocumento,
            String claveArchivo,
            String nombreOriginal,
            String hashSha256) {

        validarActor(actor);

        if (idSolicitud == null || idSolicitud <= 0
                || tipoDocumento == null
                || claveArchivo == null || claveArchivo.isBlank()
                || nombreOriginal == null || nombreOriginal.isBlank()
                || hashSha256 == null
                || !hashSha256.matches("(?i)[a-f0-9]{64}")) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Datos de evidencia legal inválidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_registrar_evidencia_legal_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idSolicitud,
                tipoDocumento,
                claveArchivo,
                nombreOriginal,
                hashSha256.toLowerCase(java.util.Locale.ROOT));
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarCargaEvidenciaLegal(
            Long actor,
            Long idSolicitud) {

        validarActor(actor);

        if (idSolicitud == null || idSolicitud <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de solicitud inválido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_carga_evidencia_legal_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idSolicitud);
    }

    @Transactional
    public JsonNode registrarAnexoContrato(
            Long actor,
            Long idContrato,
            String tipoAnexo,
            String claveArchivo,
            String nombreOriginal,
            String hashSha256) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        if (!"PLANO_LOTE".equals(tipoAnexo)
                && !"MEMORIA_DESCRIPTIVA".equals(tipoAnexo)) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Tipo de anexo inválido.");
        }

        if (claveArchivo == null || claveArchivo.isBlank()
                || nombreOriginal == null || nombreOriginal.isBlank()
                || hashSha256 == null
                || !hashSha256.matches("(?i)[a-f0-9]{64}")) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Datos o huella SHA-256 del archivo inválidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_registrar_anexo_contrato_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS varchar),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idContrato,
                tipoAnexo,
                claveArchivo,
                nombreOriginal,
                hashSha256.toLowerCase(java.util.Locale.ROOT));
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarLecturaAnexoContrato(
            Long actor,
            Long idContrato,
            Long idAnexo) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0
                || idAnexo == null || idAnexo <= 0) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificadores de contrato o anexo inválidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_lectura_anexo_contrato_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato,
                idAnexo);
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarCargaAnexoContrato(
            Long actor,
            Long idContrato,
            String tipoAnexo) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        if (!"PLANO_LOTE".equals(tipoAnexo)
                && !"MEMORIA_DESCRIPTIVA".equals(tipoAnexo)) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Tipo de anexo contractual inválido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_carga_anexo_contrato_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idContrato,
                tipoAnexo);
    }

    @Transactional(readOnly = true)
    public JsonNode listarAnexosContrato(
            Long actor,
            Long idContrato) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_anexos_contrato_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato);
    }

    @Transactional(readOnly = true)
    public JsonNode documentosPortal(Long actor,Long idContrato) {
        validarActor(actor);
        if(idContrato==null||idContrato<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Contrato inválido.");
        return ejecutar("SELECT public.sp_crm_documentos_portal_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,idContrato);
    }

    @Transactional
    public JsonNode publicarDocumentoPortal(Long actor,Long idContrato,String tipo,Long idDocumento,Boolean publicar,String motivo) {
        validarActor(actor);
        if(idContrato==null||idContrato<=0||idDocumento==null||idDocumento<=0||publicar==null
                ||(!"CONTRATO".equals(tipo)&&!"ANEXO".equals(tipo))||motivo==null||motivo.trim().length()<5||motivo.length()>500)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Datos de publicación inválidos.");
        return ejecutar("SELECT public.sp_crm_publicar_documento_portal_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS bigint),CAST(? AS boolean),CAST(? AS text))::text",
                actor,idContrato,tipo,idDocumento,publicar,motivo.trim());
    }

    @Transactional(readOnly = true)
    public JsonNode listarContratosDocumentacion(
            Long actor,
            String busqueda,
            Integer pagina,
            Integer tamano) {

        validarActor(actor);

        int paginaSegura = pagina == null ? 1 : pagina;
        int tamanoSeguro = tamano == null ? 20 : tamano;

        if (paginaSegura < 1 || paginaSegura > 100000
                || tamanoSeguro < 1 || tamanoSeguro > 100
                || (busqueda != null && busqueda.length() > 120)) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Parámetros de consulta inválidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_contratos_documentacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor,
                busqueda == null ? null : busqueda.trim(),
                paginaSegura,
                tamanoSeguro);
    }

    @Transactional(readOnly = true)
    public JsonNode listarContratosPendientes(
            Long actor,
            String busqueda,
            Integer pagina,
            Integer tamano) {

        validarActor(actor);

        int paginaSegura = pagina == null ? 1 : pagina;
        int tamanoSeguro = tamano == null ? 20 : tamano;

        if (paginaSegura < 1 || paginaSegura > 100000
                || tamanoSeguro < 1 || tamanoSeguro > 100) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Parámetros de paginación inválidos.");
        }

        if (busqueda != null && busqueda.length() > 120) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El texto de búsqueda es demasiado largo.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_contratos_pendientes_v6(
                    CAST(? AS bigint),
                    CAST(? AS varchar),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """,
                actor,
                busqueda == null ? null : busqueda.trim(),
                paginaSegura,
                tamanoSeguro);
    }

    @Transactional
    public JsonNode aprobarFirmaContrato(
            Long actor,
            Long idContrato,
            ConfirmarFirmaContratoRequest request) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato inválido.");
        }

        if (request == null
                || request.idContratoArchivo() == null
                || request.idContratoArchivo() <= 0
                || request.fechaFirma() == null
                || !request.firmaRevisada()
                || request.observaciones() == null
                || request.observaciones().trim().length() < 15
                || request.observaciones().trim().length() > 500) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Los datos de aprobación son inválidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_aprobar_firma_contrato_v8(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS date),
                    CAST(? AS boolean),
                    CAST(? AS varchar)
                )::text
                """,
                actor,
                idContrato,
                request.idContratoArchivo(),
                request.fechaFirma(),
                request.firmaRevisada(),
                request.observaciones().trim());
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarLecturaPdfContrato(
            Long actor,
            Long idContrato,
            Long idContratoArchivo) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0
                || idContratoArchivo == null
                || idContratoArchivo <= 0) {

            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El contrato o documento seleccionado es inválido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_lectura_pdf_contrato_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato,
                idContratoArchivo);
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarLecturaPdfAprobado(
            Long actor,
            Long idContrato) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El identificador del contrato es invalido.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_lectura_pdf_aprobado_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato);
    }

    @Transactional(readOnly = true)
    public JsonNode listarEvidenciasLegales(
            Long actor, Long idSolicitud) {

        validarActor(actor);

        if (idSolicitud == null || idSolicitud <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Solicitud de anulación inválida.");
        }

        return ejecutar("""
                SELECT public.sp_crm_listar_evidencias_legales_v1(
                    CAST(? AS bigint), CAST(? AS bigint)
                )::text
                """, actor, idSolicitud);
    }

    @Transactional(readOnly = true)
    public JsonNode autorizarLecturaEvidenciaLegal(
            Long actor, Long idSolicitud, Long idEvidencia) {

        validarActor(actor);

        if (idSolicitud == null || idSolicitud <= 0
                || idEvidencia == null || idEvidencia <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Solicitud o evidencia legal inválida.");
        }

        return ejecutar("""
                SELECT public.sp_crm_autorizar_lectura_evidencia_legal_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """, actor, idSolicitud, idEvidencia);
    }

    @Transactional(readOnly = true)
    public JsonNode listarCasosRevisionLegal(
            Long actor, Integer pagina, Integer tamano) {

        validarActor(actor);

        return ejecutar("""
                SELECT public.sp_crm_listar_casos_revision_legal_v1(
                    CAST(? AS bigint),
                    CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """, actor, pagina, tamano);
    }

    @Transactional
    public JsonNode registrarRevisionLegal(
            Long actor, Long idSolicitud,
            Integer versionEsperada, String resultado,
            String sustento, Long idEvidencia) {

        validarActor(actor);

        return ejecutar("""
                SELECT public.sp_crm_registrar_revision_legal_anulacion_v1(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS integer),
                    CAST(? AS varchar),
                    CAST(? AS text),
                    CAST(? AS bigint)
                )::text
                """, actor, idSolicitud, versionEsperada,
                resultado, sustento, idEvidencia);
    }

    // ===== CRM: solicitudes y revisiones de anulaciones =====
    @Transactional
    public JsonNode solicitarAnulacion(
            Long actor, String tipoOperacion, Long idOperacion,
            String categoriaMotivo, String motivo) {

        validarActor(actor);
        if (idOperacion == null || idOperacion <= 0
                || tipoOperacion == null || categoriaMotivo == null
                || motivo == null || motivo.trim().length() < 20
                || motivo.trim().length() > 2000) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos inválidos para solicitar la anulación.");
        }
        return ejecutar("""
                SELECT public.sp_crm_solicitar_anulacion_v1(
                    CAST(? AS bigint), CAST(? AS varchar),
                    CAST(? AS bigint), CAST(? AS varchar),
                    CAST(? AS text)
                )::text
                """, actor, tipoOperacion.trim(), idOperacion,
                categoriaMotivo.trim(), motivo.trim());
    }

    @Transactional(readOnly = true)
    public JsonNode listarSolicitudesAnulacion(
            Long actor, String tipo, String estado, String busqueda,
            Integer pagina, Integer tamano) {

        validarActor(actor);
        validarPaginacionAnulaciones(pagina, tamano);
        if (busqueda != null && busqueda.length() > 120) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "La búsqueda no puede superar los 120 caracteres.");
        }
        return ejecutar("""
                SELECT public.sp_crm_listar_solicitudes_anulacion_v1(
                    CAST(? AS bigint), CAST(? AS varchar),
                    CAST(? AS varchar), CAST(? AS varchar),
                    CAST(? AS integer), CAST(? AS integer)
                )::text
                """, actor, tipo, estado, busqueda, pagina, tamano);
    }

    @Transactional(readOnly = true)
    public JsonNode listarSolicitudesAnulacion(Long actor,String tipo,String estado,String busqueda,Integer pagina,Integer tamano,String proyecto,String origen,String categoria,java.time.LocalDate desde,java.time.LocalDate hasta) {
        validarActor(actor);validarPaginacionAnulaciones(pagina,tamano);
        if((busqueda!=null&&busqueda.length()>120)||(desde!=null&&hasta!=null&&desde.isAfter(hasta)))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Filtros de anulaciones inválidos.");
        return ejecutar("SELECT public.sp_crm_listar_solicitudes_anulacion_v2(CAST(? AS bigint),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS integer),CAST(? AS integer),CAST(? AS text),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS date),CAST(? AS date))::text",
            actor,tipo,estado,busqueda,pagina,tamano,proyecto,origen,categoria,desde,hasta);
    }

    @Transactional(readOnly = true)
    public JsonNode listarHistorialAnulaciones(
            Long actor, String tipo, Long idOperacion,
            Integer pagina, Integer tamano) {

        validarActor(actor);
        validarPaginacionAnulaciones(pagina, tamano);
        if (idOperacion != null && idOperacion <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El identificador de operación es inválido.");
        }
        return ejecutar("""
                SELECT public.sp_crm_listar_historial_anulaciones_v1(
                    CAST(? AS bigint), CAST(? AS varchar),
                    CAST(? AS bigint), CAST(? AS integer),
                    CAST(? AS integer)
                )::text
                """, actor, tipo, idOperacion, pagina, tamano);
    }

    @Transactional
    public JsonNode decidirSolicitudAnulacion(
            Long actor, Long idSolicitud, Integer versionEsperada,
            String accion, String justificacion) {

        validarActor(actor);
        if (idSolicitud == null || idSolicitud <= 0
                || versionEsperada == null || versionEsperada <= 0
                || accion == null || justificacion == null
                || justificacion.trim().length() < 20
                || justificacion.trim().length() > 2000) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos de decisión de anulación inválidos.");
        }
        if ("EJECUTAR".equals(accion.trim())) {
            return ejecutar("""
                SELECT public.sp_crm_ejecutar_anulacion_sin_abonos_v1(
                    CAST(? AS bigint), CAST(? AS bigint), CAST(? AS integer), CAST(? AS text)
                )::text
                """, actor, idSolicitud, versionEsperada, justificacion.trim());
        }
        return ejecutar("""
                SELECT public.sp_crm_decidir_solicitud_anulacion_v1(
                    CAST(? AS bigint), CAST(? AS bigint),
                    CAST(? AS integer), CAST(? AS varchar),
                    CAST(? AS text)
                )::text
                """, actor, idSolicitud, versionEsperada,
                accion.trim(), justificacion.trim());
    }

    @Transactional
    public JsonNode registrarRevisionFinancieraAnulacion(
            Long actor, Long idSolicitud, Integer versionEsperada,
            String resultado, String sustento) {

        validarActor(actor);
        if (idSolicitud == null || idSolicitud <= 0
                || versionEsperada == null || versionEsperada <= 0
                || resultado == null || sustento == null
                || sustento.trim().length() < 40
                || sustento.trim().length() > 2000) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Datos de revisión financiera inválidos.");
        }
        return ejecutar("""
                SELECT public.sp_crm_registrar_revision_financiera_anulacion_v1(
                    CAST(? AS bigint), CAST(? AS bigint),
                    CAST(? AS integer), CAST(? AS varchar),
                    CAST(? AS text)
                )::text
                """, actor, idSolicitud, versionEsperada,
                resultado.trim(), sustento.trim());
    }

    @Transactional
    public JsonNode enviarEvaluacionFinancieraAnulacion(Long actor,Long idSolicitud,Integer version,String resultado,java.math.BigDecimal devolucion,java.math.BigDecimal retencion,String sustento) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0||version==null||version<=0||resultado==null||sustento==null||("CONFORME".equals(resultado)&&(devolucion==null||retencion==null)))
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Evaluación financiera inválida.");
        return ejecutar("""
            SELECT public.sp_crm_enviar_evaluacion_financiera_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS varchar),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text
            """,actor,idSolicitud,version,resultado,devolucion,retencion,sustento.trim());
    }

    @Transactional
    public JsonNode proponerLiquidacionAnulacion(Long actor,Long idSolicitud,Integer version,java.math.BigDecimal devolucion,java.math.BigDecimal retencion,String sustento) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0||version==null||version<=0||devolucion==null||retencion==null||sustento==null)
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Datos de liquidación inválidos.");
        return ejecutar("""
          SELECT public.sp_crm_proponer_liquidacion_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS numeric),CAST(? AS numeric),CAST(? AS text))::text
          """,actor,idSolicitud,version,devolucion,retencion,sustento.trim());
    }

    @Transactional(readOnly=true)
    public JsonNode cuentasEgresoAnulacion(Long actor,Long idSolicitud) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Expediente inválido.");
        return ejecutar("SELECT public.sp_crm_cuentas_egreso_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,idSolicitud);
    }

    @Transactional
    public JsonNode finalizarAnulacion(Long actor,Long idSolicitud,Integer version,String sustento,Long evidenciaCierre,Long evidenciaPago,Long cuenta,java.time.LocalDate fecha,String referencia,String mecanismo,boolean liberar,boolean confirmarEgreso) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0||version==null||version<=0||sustento==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Cierre inválido.");
        return ejecutar("""
            SELECT public.sp_crm_finalizar_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS text),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS boolean),CAST(? AS boolean))::text
            """,actor,idSolicitud,version,sustento.trim(),evidenciaCierre,evidenciaPago,cuenta,fecha,referencia,mecanismo,liberar,confirmarEgreso);
    }

    @Transactional
    public JsonNode regularizarAnulacion(Long actor,Long idSolicitud,Integer version,String accion,String sustento,Long evidencia,Long cuenta,java.time.LocalDate fecha,String referencia,String mecanismo,boolean liberar) {
        validarActor(actor);
        if(idSolicitud==null||idSolicitud<=0||version==null||version<=0||accion==null||sustento==null)throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Regularización inválida.");
        return ejecutar("""
          SELECT public.sp_crm_regularizar_anulacion_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS varchar),CAST(? AS text),CAST(? AS bigint),CAST(? AS bigint),CAST(? AS date),CAST(? AS varchar),CAST(? AS varchar),CAST(? AS boolean))::text
          """,actor,idSolicitud,version,accion,sustento.trim(),evidencia,cuenta,fecha,referencia,mecanismo,liberar);
    }

    private void validarPaginacionAnulaciones(Integer pagina, Integer tamano) {
        if (pagina == null || pagina < 1 || pagina > 100000
                || tamano == null || tamano < 1 || tamano > 100) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Paginación inválida: página 1-100000 y tamaño 1-100.");
        }
    }

    private void validarActor(Long actor) {

        if (actor == null || actor <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.UNAUTHORIZED,
                    "Sesion de usuario invalida.");
        }
    }

    private JsonNode ejecutar(
            String sql,
            Object... parametros) {

        final String respuesta;

        try {
            respuesta = jdbc.queryForObject(
                    sql,
                    String.class,
                    parametros);

        } catch (DataAccessException ex) {
            boolean confirmacionFinanciera = sql.contains("sp_fin_confirmar_financiamiento_v1") || sql.contains("sp_finanzas_revisar_voucher_financiamiento_v2") || sql.contains("sp_finanzas_revisar_voucher_separacion_v1");
            ResponseStatusException traducido = traducirError(ex);
            if (confirmacionFinanciera && traducido.getReason()!=null && traducido.getReason().equals("No fue posible completar la operacion comercial.")) {
                // Dejar que el manejador global genere una referencia de soporte y clasifique SQLSTATE.
                throw ex;
            }
            if (confirmacionFinanciera && traducido.getReason()!=null && traducido.getReason().startsWith("El comprobante no puede registrarse") && java.util.Objects.toString(ex.getMostSpecificCause().getMessage(), "").contains("PAGO_DUPLICADO|")) {
                traducido = new ResponseStatusException(HttpStatus.CONFLICT,"El número de operación ya está asociado a un pago confirmado. Verifique la referencia antes de continuar.",ex);
            }
            if (traducido.getStatusCode().value() >= 500) {
                // No registrar parámetros JDBC: incluyen identidad, ficha y referencias privadas.
                String estado = "desconocido";
                String regla = "no-identificada";
                for (Throwable causa = ex; causa != null; causa = causa.getCause()) {
                    if (causa instanceof java.sql.SQLException sqlError && sqlError.getSQLState() != null) {
                        estado = sqlError.getSQLState();
                    }
                    if (causa.getMessage() != null) {
                        var codigo = java.util.regex.Pattern.compile("(?<![A-Z_])[A-Z][A-Z0-9_]{2,60}\\|").matcher(causa.getMessage());
                        if (codigo.find()) regla = codigo.group().replace("|","");
                    }
                }
                var nombre = java.util.regex.Pattern.compile("(?:public|sgi_finanzas_privado)\\.([a-z0-9_]+)\\s*\\(").matcher(sql);
                LOG.error("Fallo de operación CRM: procedimiento={}, SQLSTATE={}, regla={}",
                    nombre.find() ? nombre.group(1) : "desconocido", estado, regla);
            }
            throw traducido;
        }

        if (respuesta == null) {
            throw new ResponseStatusException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "El procedimiento no devolvio respuesta.");
        }

        try {
            JsonNode resultado = jsonMapper.readTree(respuesta);

            if (resultado == null
                    || (!resultado.isObject() && !resultado.isArray())) {
                throw new IllegalStateException(
                        "Formato de respuesta inesperado.");
            }
            return resultado;

        } catch (JacksonException ex) {
            throw new IllegalStateException(
                    "Respuesta JSON invalida desde Supabase.",
                    ex);
        }
    }

    private ResponseStatusException mapearErrorSeparacion(String msg, DataAccessException ex) {
        if (msg.contains("fuera de su cartera") || msg.contains("No tiene autorizacion")) {
            return new ResponseStatusException(HttpStatus.FORBIDDEN, "No autorizado para esta operacion.", ex);
        }
        if (msg.contains("no existe o esta inactivo") || msg.contains("no existe.")) {
            return new ResponseStatusException(HttpStatus.NOT_FOUND, "Recurso no encontrado.", ex);
        }
        if (msg.contains("exactamente S/ 500.00") || msg.contains("comprobante de pago es obligatorio")
                || msg.contains("Formato de comprobante no permitido") || msg.contains("excede el tamano maximo")
                || msg.contains("requiere numero de operacion") || msg.contains("motivo claro de rechazo")) {
            return new ResponseStatusException(HttpStatus.BAD_REQUEST, "Datos invalidos para la separacion.", ex);
        }
        if (msg.contains("no se encuentra disponible") || msg.contains("ya cuenta con una reserva")
                || msg.contains("proceso de venta en curso") || msg.contains("ya fue evaluado")) {
            return new ResponseStatusException(HttpStatus.CONFLICT, "El lote o voucher no esta disponible.", ex);
        }
        return null;
    }

    /**
     * Errores funcionales de anulaciones y códigos heredados antes no alcanzables.
     * Evita que rechazos de negocio se devuelvan equivocadamente como HTTP 503.
     */
    private ResponseStatusException mapearErrorAnulacion(
            String mensaje, DataAccessException ex) {

        if (mensaje.contains("SOLICITUD_NO_EXISTE|")
                || mensaje.contains("EVIDENCIA_NO_EXISTE|")
                || mensaje.contains("VENTA_NO_EXISTE|")
                || mensaje.contains("OPERACION_NO_EXISTE|")
                || mensaje.contains("LOTE_NO_EXISTE|")) {
            return new ResponseStatusException(HttpStatus.NOT_FOUND,
                    "La solicitud, evidencia o venta indicada no existe.", ex);
        }

        if (mensaje.contains("CONFIGURACION_INVALIDA|")) {
            return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "La configuración de Storage o del módulo requiere revisión.", ex);
        }

        if (mensaje.contains("SOLICITUD_DUPLICADA|")
                || mensaje.contains("VERSION_DESACTUALIZADA|")
                || mensaje.contains("SOLICITUD_CERRADA|")
                || mensaje.contains("SOLICITUD_NO_ADMISIBLE|")
                || mensaje.contains("TRANSICION_INVALIDA|")
                || mensaje.contains("OPERACION_NO_SOLICITABLE|")
                || mensaje.contains("OPERACION_INVALIDA|")
                || mensaje.contains("VENTA_NO_CANCELABLE|")
                || mensaje.contains("REVISION_OBLIGATORIA|")
                || mensaje.contains("REVISION_DESACTUALIZADA|")
                || mensaje.contains("REVISION_LEGAL_OBLIGATORIA|")
                || mensaje.contains("REVISION_LEGAL_DESACTUALIZADA|")
                || mensaje.contains("EVIDENCIA_REQUERIDA|")
                || mensaje.contains("EVIDENCIA_ALTERADA|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "La solicitud no cumple las condiciones actuales. Revise su estado y documentación.", ex);
        }

        return null;
    }

    private ResponseStatusException traducirError(
            DataAccessException ex) {

        StringBuilder errores = new StringBuilder();

        for (Throwable causa = ex; causa != null; causa = causa.getCause()) {

            if (causa.getMessage() != null) {
                errores.append(causa.getMessage()).append(' ');
            }
        }

        String mensaje = errores.toString();

        // Rechazos explícitos de la formalización: nunca reportarlos como caída del servicio.
        if (mensaje.contains("UBICACION_INVALIDA|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione país, departamento, provincia y distrito válidos en la ficha contractual.",ex);
        if (mensaje.contains("ESTADO_CIVIL_INVALIDO|") || mensaje.contains("CONYUGE_REQUERIDO|") || mensaje.contains("CONYUGE_INVALIDO|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise el estado civil y los datos del cónyuge en la ficha contractual.",ex);
        if (mensaje.contains("DATOS_COMPRADOR_INVALIDOS|") || mensaje.contains("DATOS_COMPRADOR_REQUERIDOS|") || mensaje.contains("IDENTIDAD_NO_VERIFICADA|") || mensaje.contains("IDENTIDAD_NO_APTA|") || mensaje.contains("DOCUMENTO_INVALIDO|") || mensaje.contains("CATALOGO_INVALIDO|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los datos personales, documento, contacto y cotejo de identidad del comprador.",ex);
        if (mensaje.contains("CORREO_EN_USO|") || mensaje.contains("uq_personas_email_principal_activo"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El correo del comprador ya está asociado a otra persona. Corrija el correo en la ficha contractual y vuelva a confirmar.",ex);
        if (mensaje.contains("DOCUMENTO_VERIFICADO|") || mensaje.contains("CORREO_VERIFICADO|") || mensaje.contains("TELEFONO_VERIFICADO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"Los datos verificados no pueden modificarse sin su procedimiento de verificación.",ex);
        if (mensaje.contains("CONDICIONES_CAMBIO|") || mensaje.contains("RESERVA_PENDIENTE|") || mensaje.contains("RESERVA_CAMBIO|") || mensaje.contains("VENTA_NO_APTA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La reserva o las condiciones de venta cambiaron. Actualice las reservas y vuelva a validar.",ex);
        if (mensaje.contains("VOUCHER_REQUERIDO|") || mensaje.contains("VOUCHER_NO_CARGADO|") || mensaje.contains("ARCHIVOS_INVALIDOS|") || mensaje.contains("PAGO_INVALIDO|") || mensaje.contains("METODO_PAGO_INVALIDO|") || mensaje.contains("OPERACION_REQUERIDA|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise el método de pago, número de operación y comprobante individual de cada lote.",ex);
        if (mensaje.contains("LOTE_DUPLICADO|") || mensaje.contains("INICIAL_INVALIDA|") || mensaje.contains("TASA_FIJA|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los lotes y las condiciones de financiamiento.",ex);


        if (mensaje.contains("COMERCIAL_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El lote no está habilitado por la política comercial vigente.", ex);
        }
        if (mensaje.contains("COMERCIAL_PRECIO_CAMBIO|") || mensaje.contains("COMERCIAL_INMUTABLE|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "Las condiciones comerciales cambiaron. Actualice el precio y consulte a Gerencia.", ex);
        }

        ResponseStatusException errorSep = mapearErrorSeparacion(mensaje, ex);
        if (errorSep != null) {
            return errorSep;
        }

        ResponseStatusException errorAnulacion = mapearErrorAnulacion(mensaje, ex);
        if (errorAnulacion != null) {
            return errorAnulacion;
        }

        // Finanzas versionadas: conflictos de aceptación no son fallas del servidor.
        // Mantener el rechazo atómico de PostgreSQL; nunca confirmar con otra política.
        if (mensaje.contains("POLITICA_CAMBIO|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "La política financiera cambió. Actualice las condiciones y confirme nuevamente.", ex);
        }
        if (mensaje.contains("POLITICA_REQUERIDA|")
                || mensaje.contains("FINANCIAMIENTO_INVALIDO|")
                || mensaje.contains("SEPARACION_MONTO_INVALIDO|")) {
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "Las condiciones financieras enviadas no coinciden con la política autorizada.", ex);
        }
        if (mensaje.contains("POLITICA_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,
                    "No se pudo obtener la política financiera vigente para la operación.", ex);
        }
        if (mensaje.contains("POLITICA_INMUTABLE|") || mensaje.contains("POLITICA_INVALIDA|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "La política aceptada por esta operación no admite cambios.", ex);
        }


        if (mensaje.contains("CUOTA_PREVIA_EN_REVISION|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"Existe una cuota anterior pendiente de revisión en este contrato. Atienda ese comprobante antes de confirmar este cobro.",ex);
        // Validaciones financieras explícitas: conservar el rollback y no revelar mensajes SQL.
        if (mensaje.contains("SALDO_CAMBIO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El saldo de una o más cuotas cambió. Actualice la bandeja y revise el importe antes de confirmar.",ex);
        if (mensaje.contains("CUENTA_DECLARADA_DISTINTA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La cuenta verificada debe coincidir con la cuenta receptora declarada en el comprobante.",ex);
        if (mensaje.contains("METODO_INCOMPATIBLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El método de pago no corresponde al tipo de cuenta receptora. El efectivo se concilia en caja; Yape/Plin en billetera digital; los depósitos y transferencias en cuentas bancarias.",ex);
        if (mensaje.contains("REFERENCIA_OBLIGATORIA|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Falta la referencia bancaria original del comprobante.",ex);
        if (mensaje.contains("REFERENCIA_DUPLICADA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La referencia bancaria ya está registrada en otro pago confirmado.",ex);
        if (mensaje.contains("CUENTA_NO_APTA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La cuenta receptora está inactiva, cerrada o no es compatible con la moneda o el medio de pago.",ex);
        if (mensaje.contains("CUENTA_OBLIGATORIA|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione la cuenta receptora verificada.",ex);
        if (mensaje.contains("ARCHIVO_NO_VERIFICABLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"No se pudo verificar la evidencia del pago. Revise los archivos del comprobante.",ex);
        if (mensaje.contains("COBRO_NO_APTO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La cuenta receptora o la evidencia del cobro no está disponible. Revise ambos datos.",ex);
        if (mensaje.contains("MONTO_INCONSISTENTE|") || mensaje.contains("DESGLOSE_NO_APTO|") || mensaje.contains("EVIDENCIA_NO_DESGLOSADA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El importe o desglose del comprobante no coincide con los destinos del pago. Revise las cuotas y documentos.",ex);
        if (mensaje.contains("CONCILIACION_CONFLICTO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El pago ya fue procesado, revertido o presenta una conciliación inconsistente. Revise el historial antes de continuar.",ex);
        if (mensaje.contains("CONCILIACION_INCOMPLETA|") || mensaje.contains("APLICACION_INCOMPLETA|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"No se pudo conciliar y aplicar el importe completo. No se confirmó el cobro en este intento; revise la operación.",ex);
        if (mensaje.contains("PAGO_INCONSISTENTE|") || mensaje.contains("PAGO_NO_APTO|") || mensaje.contains("VOUCHER_NO_APTO|") || mensaje.contains("COMPROBANTE_NO_APTO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"El pago o comprobante no cumple las condiciones para confirmarse. Revise su estado, importe y evidencia.",ex);
        if (mensaje.contains("INICIAL_NO_DISPONIBLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"La inicial no tiene saldo disponible o cambió de estado.",ex);
        if (mensaje.contains("CATEGORIA_NO_APTA|") || mensaje.contains("AUDITORIA_FALLIDA|"))
            return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo completar el registro financiero por una configuración o auditoría pendiente. Contacte al administrador.",ex);

        // Imputación de dinero confirmado / reversión auditada 5.3.4.
        if(mensaje.contains("AUTOANULACION_DENEGADA|")) {
            return new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "La aplicación debe ser revertida por otra persona autorizada.",ex);
        }
        if(mensaje.contains("APLICACION_NO_DISPONIBLE|")
                ||mensaje.contains("PAGO_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.NOT_FOUND,
                    "El pago o la aplicación no está disponible para esta operación.",ex);
        }
        if(mensaje.contains("APLICACION_CERRADA|")
                ||mensaje.contains("SOLICITUD_DUPLICADA|")
                ||mensaje.contains("DESTINO_INVALIDO|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "La aplicación cambió de estado o el destino no corresponde al pago.",ex);
        }
        if(mensaje.contains("MONTO_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El importe supera el saldo disponible del pago o del destino.",ex);
        }

        // Revisión independiente 5.3.3: no revelar vouchers de terceros.
        if(mensaje.contains("AUTOAPROBACION_DENEGADA|")) {
            return new ResponseStatusException(HttpStatus.FORBIDDEN,
                    "Quien registró el comprobante no puede revisarlo.",ex);
        }
        if(mensaje.contains("VOUCHER_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.NOT_FOUND,
                    "El comprobante no está disponible para revisión de cuotas.",ex);
        }
        if(mensaje.contains("REVISION_CERRADA|")
                ||mensaje.contains("MONTO_NO_DISPONIBLE|")
                ||mensaje.contains("CUOTA_NO_DISPONIBLE|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El comprobante ya fue revisado o la cuota cambió de estado. Actualice la bandeja.",ex);
        }

        // Errores funcionales del registro de cuotas (5.3.2).
        // Los identificadores ajenos y los archivos inexistentes no se revelan.
        if (mensaje.contains("CARGA_NO_DISPONIBLE|")
                || mensaje.contains("ARCHIVO_NO_EXISTE|")) {
            return new ResponseStatusException(HttpStatus.NOT_FOUND,
                    "No se encontró una carga o comprobante disponible para su usuario.", ex);
        }
        if (mensaje.contains("CARGA_EXPIRADA|")
                || mensaje.contains("CUOTA_NO_DISPONIBLE|")
                || mensaje.contains("PAGO_DUPLICADO|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El comprobante no puede registrarse con su estado actual. Revise la cuota, fecha o número de operación.", ex);
        }
        if (mensaje.contains("IMPORTE_INVALIDO|")) {
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,
                    "El importe declarado supera el saldo real pendiente de la cuota.", ex);
        }

        if (mensaje.contains("VENTA_NO_DISPONIBLE|")
                || mensaje.contains("COMPROBANTE_NO_DISPONIBLE|")) {
            // Evita revelar si una venta existe fuera del alcance autorizado.
            return new ResponseStatusException(
                    HttpStatus.NOT_FOUND,
                    "No se encontró la venta o el comprobante en su cartera autorizada.",
                    ex);
        }

        if (mensaje.contains("DENEGADO|")) {
            return new ResponseStatusException(
                    HttpStatus.FORBIDDEN,
                    "No tiene permisos para realizar esta operacion.",
                    ex);
        }

        if (mensaje.contains("PROSPECTO_NO_EXISTE|")) {
            return new ResponseStatusException(
                    HttpStatus.NOT_FOUND,
                    "El prospecto no existe o esta inactivo.",
                    ex);
        }

        if (mensaje.contains("DATOS_INVALIDOS|")) {
            return new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Los datos comerciales son invalidos.",
                    ex);
        }

        if (mensaje.contains("INTERES_CAMBIO|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El interés anterior ya cambió o el nuevo ya está activo. Vuelva a seleccionar el cliente.", ex);
        }
        if (mensaje.contains("INTERES_COMPROMETIDO|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,
                    "El proyecto anterior tiene una separación o venta sin cerrar. Gestione esa operación antes de cambiar el interés.", ex);
        }
        if (mensaje.contains("PROSPECTO_NO_ELEGIBLE|")
                || mensaje.contains("YA_COMPRADOR|")
                || mensaje.contains("ASESOR_INVALIDO|")
                || mensaje.contains("LOTE_NO_DISPONIBLE|")
                || mensaje.contains("PROYECTO_INVALIDO|")
                || mensaje.contains("RESERVA_INVALIDA|")
                || mensaje.contains("VENTA_EXISTENTE|")
                || mensaje.contains("PRECIO_NO_COINCIDE|")
                || mensaje.contains("PRECIO_NO_DISPONIBLE|")) {

            if (mensaje.contains("VENTA_NO_EXISTE|")) {
                return new ResponseStatusException(
                        HttpStatus.NOT_FOUND,
                        "La venta solicitada no existe.",
                        ex);
            }

            if (mensaje.contains("VENTA_NO_CANCELABLE|")) {
                return new ResponseStatusException(
                        HttpStatus.CONFLICT,
                        "La venta no puede cancelarse porque ya no cumple "
                                + "las condiciones de una operación pendiente.",
                        ex);
            }

            if (mensaje.contains("OPERACION_INVALIDA|")) {
                return new ResponseStatusException(
                        HttpStatus.CONFLICT,
                        "La operación no superó las validaciones comerciales.",
                        ex);
            }

            if (mensaje.contains("CONFIGURACION_INVALIDA|")) {
                return new ResponseStatusException(
                        HttpStatus.SERVICE_UNAVAILABLE,
                        "La configuración comercial requiere revisión.",
                        ex);
            }

            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "La operacion no cumple las condiciones comerciales vigentes.",
                    ex);
        }

        if (mensaje.contains("CONTRATO_NO_EXISTE|")) {
            return new ResponseStatusException(
                    HttpStatus.NOT_FOUND,
                    "El contrato solicitado no existe.",
                    ex);
        }

        if (mensaje.contains("SUBSANACION_PENDIENTE|") || mensaje.contains("SUBSANACION_NO_APTA|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,"El comprobante tiene una observación pendiente o su estado cambió.",ex);
        }
        if (mensaje.contains("PAGO_NO_CONCILIADO|") || mensaje.contains("SEPARACION_NO_CONCILIADA|")) {
            return new ResponseStatusException(HttpStatus.CONFLICT,"Debe completarse la conciliación financiera antes de continuar.");
        }
        if (mensaje.contains("CONTRATO_NO_EDITABLE|")) {
            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "El contrato no admite nuevas evidencias "
                            + "en su estado actual.",
                    ex);
        }

        if (mensaje.contains("ARCHIVO_NO_EXISTE|")) {
            return new ResponseStatusException(
                    HttpStatus.NOT_FOUND,
                    "El archivo PDF no existe en Storage.",
                    ex);
        }

        if (mensaje.contains("ARCHIVO_INVALIDO|")) {
            return new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "El archivo no cumple las condiciones "
                            + "de almacenamiento seguro.",
                    ex);
        }

        if (mensaje.contains("ARCHIVO_DUPLICADO|")) {
            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "Este archivo ya está asociado a un contrato.",
                    ex);
        }

        if (mensaje.contains("FIRMA_INVALIDA|")) {
            return new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "La fecha o revisión de firma es inválida.",
                    ex);
        }

        if (mensaje.contains("FIRMA_SIN_EVIDENCIA|")) {
            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "El contrato no cuenta con un PDF válido y vigente.",
                    ex);
        }

        if (mensaje.contains("CONTRATO_NO_APROBABLE|")) {
            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "El contrato no cumple las condiciones de aprobación.",
                    ex);
        }

        if (mensaje.contains("PLAN_INCONSISTENTE|")) {
            return new ResponseStatusException(
                    HttpStatus.CONFLICT,
                    "El plan de pagos requiere revisión antes de aprobar.",
                    ex);
        }

        return new ResponseStatusException(
                HttpStatus.SERVICE_UNAVAILABLE,
                "No fue posible completar la operacion comercial.",
                ex);
    }

    @Transactional(readOnly = true)
    public JsonNode listarPdfReemplazosPendientes(
            Long actor, Long idContrato) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificador de contrato invalido.");
        }

        return ejecutar("""
                SELECT jsonb_build_object(
                    'items',
                    public.sp_crm_listar_pdf_reemplazos_pendientes_v6(
                        CAST(? AS bigint),
                        CAST(? AS bigint)
                    )
                )::text
                """,
                actor,
                idContrato).path("items");
    }

    @Transactional
    public JsonNode marcarPdfReemplazoEliminado(
            Long actor, Long idContrato, Long idReemplazo) {

        validarActor(actor);

        if (idContrato == null || idContrato <= 0
                || idReemplazo == null || idReemplazo <= 0) {
            throw new ResponseStatusException(
                    HttpStatus.BAD_REQUEST,
                    "Identificadores invalidos.");
        }

        return ejecutar("""
                SELECT public.sp_crm_marcar_pdf_reemplazo_eliminado_v6(
                    CAST(? AS bigint),
                    CAST(? AS bigint),
                    CAST(? AS bigint)
                )::text
                """,
                actor,
                idContrato,
                idReemplazo);
    }

}