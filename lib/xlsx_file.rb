# frozen_string_literal: true

require "zip"

# Minimal xlsx generator for plain data exports: no styles, no formulas.
# Rows are compressed as soon as they are added instead of building the whole workbook in memory,
# which is what makes rubyXL slow on exports with thousands of rows.
#
#   XlsxFile.generate do |xlsx|
#     xlsx.add_sheet("People") do |sheet|
#       sheet << %w[id name]
#       sheet << [1, "Mario"]
#     end
#   end # => String, the binary content of the file.
class XlsxFile
  CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

  XML_HEADER = %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n)
  MAIN_NAMESPACE = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
  RELATIONSHIPS_NAMESPACE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  PACKAGE_NAMESPACE = "http://schemas.openxmlformats.org/package/2006"

  # Default style only. The file is optional for Excel, but some readers (e.g. roo) require it.
  STYLES_XML = <<~XML.delete("\n").freeze
    <styleSheet xmlns="#{MAIN_NAMESPACE}">
    <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
    <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
    <borders count="1"><border/></borders>
    <cellStyleXfs count="1"><xf/></cellStyleXfs>
    <cellXfs count="1"><xf/></cellXfs>
    </styleSheet>
  XML

  # Characters that are not allowed in XML 1.0: Excel refuses to open files containing them.
  INVALID_XML_CHARS = "\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF"

  # Receives the rows of a single sheet.
  class Sheet
    COLUMN_NAMES = ("A".."ZZ").to_a.freeze

    def initialize(zip)
      @zip = zip
      @row_number = 0
    end

    # @param [Array] values. Numbers are kept as numbers, nil is an empty cell, anything else is written as text.
    def <<(values)
      @row_number += 1
      cells = values.each_with_index.map { |value, index| cell("#{COLUMN_NAMES[index]}#{@row_number}", value) }

      @zip << %(<row r="#{@row_number}">#{cells.join}</row>)
      self
    end

    private

    def cell(reference, value)
      case value
      when nil then nil
      when Integer, Float then %(<c r="#{reference}"><v>#{value}</v></c>)
      else %(<c r="#{reference}" t="inlineStr"><is><t xml:space="preserve">#{escape(value.to_s)}</t></is></c>)
      end
    end

    def escape(text)
      CGI.escapeHTML(text.delete(INVALID_XML_CHARS))
    end
  end

  def self.generate(&)
    Zip::OutputStream.write_buffer { |zip| new(zip).write(&) }.string
  end

  def initialize(zip)
    @zip = zip
    @sheet_names = []
  end

  def write
    yield self
    write_workbook
  end

  def add_sheet(name)
    @sheet_names << name

    add_file("xl/worksheets/sheet#{@sheet_names.size}.xml") do
      @zip << %(<worksheet xmlns="#{MAIN_NAMESPACE}"><sheetData>)
      yield Sheet.new(@zip)
      @zip << "</sheetData></worksheet>"
    end
  end

  private

  def add_file(path)
    @zip.put_next_entry(path)
    @zip << XML_HEADER
    yield
  end

  def write_workbook
    add_file("xl/styles.xml") { @zip << STYLES_XML }
    add_file("xl/workbook.xml") { @zip << workbook_xml }
    add_file("xl/_rels/workbook.xml.rels") { @zip << workbook_relationships_xml }
    add_file("_rels/.rels") { @zip << relationships_xml(relationship(1, "officeDocument", "xl/workbook.xml")) }
    add_file("[Content_Types].xml") { @zip << content_types_xml }
  end

  def workbook_xml
    sheets = each_sheet { |name, id| %(<sheet name="#{CGI.escapeHTML(name)}" sheetId="#{id}" r:id="rId#{id}"/>) }

    %(<workbook xmlns="#{MAIN_NAMESPACE}" xmlns:r="#{RELATIONSHIPS_NAMESPACE}"><sheets>#{sheets}</sheets></workbook>)
  end

  def workbook_relationships_xml
    sheets = each_sheet { |_name, id| relationship(id, "worksheet", "worksheets/sheet#{id}.xml") }

    relationships_xml(sheets + relationship(@sheet_names.size + 1, "styles", "styles.xml"))
  end

  def content_types_xml
    sheets = each_sheet { |_name, id| content_type("/xl/worksheets/sheet#{id}.xml", "worksheet") }

    <<~XML.delete("\n")
      <Types xmlns="#{PACKAGE_NAMESPACE}/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      #{content_type("/xl/workbook.xml", "sheet.main")}
      #{content_type("/xl/styles.xml", "styles")}
      #{sheets}
      </Types>
    XML
  end

  def content_type(path, type)
    type = "application/vnd.openxmlformats-officedocument.spreadsheetml.#{type}+xml"

    %(<Override PartName="#{path}" ContentType="#{type}"/>)
  end

  def relationships_xml(relationships)
    %(<Relationships xmlns="#{PACKAGE_NAMESPACE}/relationships">#{relationships}</Relationships>)
  end

  def relationship(id, type, target)
    %(<Relationship Id="rId#{id}" Type="#{RELATIONSHIPS_NAMESPACE}/#{type}" Target="#{target}"/>)
  end

  def each_sheet
    @sheet_names.each.with_index(1).map { |name, id| yield(name, id) }.join
  end
end
