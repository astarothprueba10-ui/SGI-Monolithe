package monolithe.core_service.controller;

import lombok.RequiredArgsConstructor;
import monolithe.core_service.service.PortalClienteService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import tools.jackson.databind.JsonNode;

@RestController
@RequestMapping("/api/core/gestion-soporte")
@RequiredArgsConstructor
@PreAuthorize("hasAnyAuthority('ROLE_ADMINISTRADOR','ROLE_GERENCIA')")
public class GestionSoporteController {
    private final PortalClienteService service;
    public record ActualizarRequest(@NotBlank @Pattern(regexp="EN_REVISION|RESUELTO") String estado,@Size(max=2000) String respuesta) {}
    public record PerfilRequest(@Size(max=600) String descripcion,@Size(max=280000) String foto) {}
    @GetMapping("/tickets")
    public ResponseEntity<JsonNode> tickets(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.gestionSoporte(PortalClienteController.obtenerActor(jwt)));
    }
    @PostMapping("/tickets/{id}")
    public ResponseEntity<JsonNode> actualizar(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody ActualizarRequest r) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.actualizarTicket(PortalClienteController.obtenerActor(jwt),id,r.estado(),r.respuesta()));
    }
    @GetMapping("/tickets/{id}/evidencia")
    public ResponseEntity<JsonNode> evidencia(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.evidenciaGestion(PortalClienteController.obtenerActor(jwt),id));
    }
    @GetMapping("/perfiles")
    public ResponseEntity<JsonNode> perfiles(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.perfilesAsesor(PortalClienteController.obtenerActor(jwt)));
    }
    @PostMapping("/perfiles/{id}")
    public ResponseEntity<JsonNode> guardar(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody PerfilRequest r) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.guardarPerfilAsesor(PortalClienteController.obtenerActor(jwt),id,r.descripcion(),r.foto()));
    }
}
