function(fooyin_prepare_macos_icu)
    if(NOT APPLE)
        return()
    endif()

    get_filename_component(_fooyin_icu_library_dir "${ICU_UC_LIBRARY_RELEASE}" DIRECTORY)
    get_filename_component(_fooyin_icu_uc_name "${ICU_UC_LIBRARY_RELEASE}" NAME)
    get_filename_component(_fooyin_icu_i18n_name "${ICU_I18N_LIBRARY_RELEASE}" NAME)
    string(REPLACE "libicuuc" "libicudata" _fooyin_icu_data_name "${_fooyin_icu_uc_name}")
    set(_fooyin_icu_data_library "${_fooyin_icu_library_dir}/${_fooyin_icu_data_name}")

    file(REAL_PATH "${ICU_UC_LIBRARY_RELEASE}" _fooyin_icu_uc_realpath)
    file(REAL_PATH "${ICU_I18N_LIBRARY_RELEASE}" _fooyin_icu_i18n_realpath)
    file(REAL_PATH "${_fooyin_icu_data_library}" _fooyin_icu_data_realpath)

    # Homebrew's unversioned linker symlinks resolve to libraries whose load
    # commands reference ABI-versioned siblings (e.g. libicudata.78.dylib).
    # Preserve those names when copying ICU into the application bundle.
    string(REGEX MATCH "^[0-9]+" _fooyin_icu_major "${ICU_VERSION}")
    set(_fooyin_icu_uc_name "libicuuc.${_fooyin_icu_major}.dylib")
    set(_fooyin_icu_i18n_name "libicui18n.${_fooyin_icu_major}.dylib")
    set(_fooyin_icu_data_name "libicudata.${_fooyin_icu_major}.dylib")

    set(FOOYIN_ICU_INCLUDE_DIR "${ICU_INCLUDE_DIR}" PARENT_SCOPE)
    set(FOOYIN_ICU_UC_LIBRARY_NAME "${_fooyin_icu_uc_name}" PARENT_SCOPE)
    set(FOOYIN_ICU_I18N_LIBRARY_NAME "${_fooyin_icu_i18n_name}" PARENT_SCOPE)
    set(FOOYIN_ICU_DATA_LIBRARY_NAME "${_fooyin_icu_data_name}" PARENT_SCOPE)
    set(FOOYIN_ICU_UC_LIBRARY_REALPATH "${_fooyin_icu_uc_realpath}" PARENT_SCOPE)
    set(FOOYIN_ICU_I18N_LIBRARY_REALPATH "${_fooyin_icu_i18n_realpath}" PARENT_SCOPE)
    set(FOOYIN_ICU_DATA_LIBRARY_REALPATH "${_fooyin_icu_data_realpath}" PARENT_SCOPE)
endfunction()
