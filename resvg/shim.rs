
// --- puikit-resvg: appended to crates/c-api/lib.rs by the build (resvg/shim.rs) ---
//
// resvg_get_image_size returns a struct of two floats by value. On Windows
// ARM64, ctypes (libffi) reads such a return from the wrong registers, so
// PuiKit asks for the size through pointers instead. Nothing else is added.

/// @brief Writes the image size, as resvg_get_image_size returns it.
#[unsafe(no_mangle)]
pub extern "C" fn pkr_image_size(
    tree: *const resvg_render_tree,
    width: *mut f32,
    height: *mut f32,
) {
    let size = resvg_get_image_size(tree);
    unsafe {
        assert!(!width.is_null() && !height.is_null());
        *width = size.width;
        *height = size.height;
    }
}
