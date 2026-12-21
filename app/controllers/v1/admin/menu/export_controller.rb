# frozen_string_literal: true

module V1::Admin::Menu
  # Export menu utils
  class ExportController < ApplicationController
    # GET /v1/admin/menu/export
    def export
      send_data ::Menu::ExportMenu.run!, filename: "menu.xlsx", type: XlsxFile::CONTENT_TYPE
    end
  end
end
