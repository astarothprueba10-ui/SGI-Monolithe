package monolithe.core_service.controller;
import java.math.BigDecimal;
import monolithe.core_service.service.CommercialMfaClient;
import java.time.LocalDate;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@RestController
@RequestMapping("/api/core/crm/anulaciones/politica-retenciones")
@RequiredArgsConstructor
public class PoliticaRetencionesController {
 private final JdbcTemplate jdbc;
 private final JsonMapper mapper;
 private final CommercialMfaClient mfa;
 public record Aprobar(@NotNull @Positive Long idPolitica,@NotBlank @Size(min=10,max=1000) String sustento){}
 public record Enviar(@NotNull @Positive Integer version,@NotNull Boolean aplica,@NotBlank @Size(min=40,max=2000) String sustento){}
 public record Borrador(@NotNull LocalDate desde,@NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasa,@NotBlank @Size(min=10,max=1000) String sustento){}
 @GetMapping
 @PreAuthorize("hasAuthority('annulments.view') and (hasAuthority('annulments.approve') or hasAuthority('annulments.review_finance'))")
 public ResponseEntity<JsonNode> listar(@AuthenticationPrincipal Jwt jwt){
  return ejecutar("SELECT public.sp_crm_politicas_retencion_borrador_listar_v1(CAST(? AS bigint))::text",AsesoresFundamentosController.actor(jwt));
 }
 @GetMapping("/vigente")
 @PreAuthorize("hasAuthority('annulments.view')")
 public ResponseEntity<JsonNode> vigente(@AuthenticationPrincipal Jwt jwt){return ejecutar("SELECT public.sp_crm_retencion_vigente_v1(CAST(? AS bigint))::text",AsesoresFundamentosController.actor(jwt));}
 @PostMapping
 @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
 public ResponseEntity<JsonNode> crear(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Borrador r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
  mfa.exigir(jwt,0,"ASESOR_RETENCION_CONFIGURAR",r,token);
  return ejecutar("SELECT public.sp_crm_politica_retencion_configurar_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS numeric),CAST(? AS text))::text",AsesoresFundamentosController.actor(jwt),r.desde(),r.tasa(),r.sustento());
 }
 @GetMapping("/resumen-finanzas")
 @PreAuthorize("hasAuthority('finance.view') and hasAuthority('annulments.view')")
 public ResponseEntity<JsonNode> resumenFinanzas(@AuthenticationPrincipal Jwt jwt,@RequestParam LocalDate desde,@RequestParam LocalDate hasta){
  return ejecutar("SELECT public.sp_finanzas_retenciones_anulaciones_v1(CAST(? AS bigint),CAST(? AS date),CAST(? AS date))::text",AsesoresFundamentosController.actor(jwt),desde,hasta);
 }
 @PostMapping("/aprobar")
 @PreAuthorize("hasAuthority('ROLE_GERENCIA') and hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
 public ResponseEntity<JsonNode> aprobar(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Aprobar r,@RequestHeader(value="X-Commercial-Approval",required=false) String token){
  mfa.exigir(jwt,0,"ASESOR_RETENCION",r,token);
  return ejecutar("SELECT public.sp_crm_politica_retencion_aprobar_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text))::text",AsesoresFundamentosController.actor(jwt),r.idPolitica(),r.sustento());
 }
 @PostMapping("/expedientes/{id}/enviar")
 @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_finance') and !hasAuthority('annulments.approve') and !hasAuthority('annulments.reject')")
 public ResponseEntity<JsonNode> enviar(@AuthenticationPrincipal Jwt jwt,@PathVariable long id,@Valid @RequestBody Enviar r){
  return ejecutar("SELECT public.sp_crm_enviar_retencion_desglosada_v1(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS boolean),CAST(? AS text))::text",AsesoresFundamentosController.actor(jwt),id,r.version(),r.aplica(),r.sustento());
 }
 @GetMapping("/expedientes/{id}")
 @PreAuthorize("hasAuthority('annulments.view') and (hasAuthority('annulments.approve') or hasAuthority('annulments.review_finance') or hasAuthority('annulments.review_legal'))")
 public ResponseEntity<JsonNode> previsualizar(@AuthenticationPrincipal Jwt jwt,@PathVariable long id,@RequestParam int version,@RequestParam(required=false) Long politica){
  return ejecutar("SELECT public.sp_crm_retencion_expediente_v2(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS integer),CAST(? AS bigint))::text",AsesoresFundamentosController.actor(jwt),id,version,politica);
 }
 private ResponseEntity<JsonNode> ejecutar(String sql,Object... args){
  try{return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapper.readTree(jdbc.queryForObject(sql,String.class,args)));}
  catch(DataAccessException ex){
   String m=ex.getMostSpecificCause().getMessage();
   if(m!=null&&m.contains("DENEGADO|"))throw new ResponseStatusException(HttpStatus.FORBIDDEN,"No tienes autorización para esta consulta u operación.");
   if(m!=null&&m.contains("VERSION_DESACTUALIZADA|"))throw new ResponseStatusException(HttpStatus.CONFLICT,"Actualiza el expediente antes de volver a consultar.");
   if(m!=null&&(m.contains("REVISION_OBLIGATORIA|")||m.contains("REVISION_DESACTUALIZADA|")))throw new ResponseStatusException(HttpStatus.CONFLICT,"La propuesta requiere conciliación o una nueva revisión.");
   if(m!=null&&m.contains("DATOS_INVALIDOS|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revisa fecha, tasa, sustento y versión de la configuración.");
   throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No fue posible consultar o guardar la configuración de retenciones.");
  }
 }
}
