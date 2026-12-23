--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Text_IO;

with Track;

package body Sections is

   function Count return Natural is
     (if Track.Is_Stage then 0
      else Integer'Max (3, Integer'Min (Most, Integer (Track.Length / 1800.0))));

   --  The straightest place near an even share of the lap
   function From (K : Section_Id) return Float is
      Share : constant Float := Track.Length / Float (Count);
      Even : constant Integer := Integer (Float (K - 1) * Share / Track.Spacing);
      Search : constant Integer := Integer (0.3 * Share / Track.Spacing);
      Reach : constant Integer := Integer (60.0 / Track.Spacing);
      Best : Integer := Even;
      Best_Bend : Float := Float'Last;
   begin
      if K = 1 then
         return 0.0;
      end if;
      for I in Even - Search .. Even + Search loop
         if (I - Even) mod 4 = 0 then
            declare
               --  (of two as straight, the one nearer the even share)
               Bend : Float := 0.02 * Float (abs (I - Even)) / Float (Search);
            begin
               for J in -Reach .. Reach loop
                  Bend := Bend + abs Track.Samples (Track.Next (0, I + J)).Kappa;
               end loop;
               if Bend < Best_Bend then
                  Best_Bend := Bend;
                  Best := I;
               end if;
            end;
         end if;
      end loop;
      return Track.Samples (Best).S;
   end From;

   function Upto (K : Section_Id) return Float is
     (if K >= Count then Track.Length else From (K + 1));

   function Km (S : Float) return String is
      Tenths : constant Natural := Natural (S / 100.0);
      W : constant String := Natural'Image (Tenths / 10);
      F : constant String := Natural'Image (Tenths mod 10);
   begin
      return W (W'First + 1 .. W'Last) & "." & F (F'First + 1 .. F'Last);
   end Km;

   function Label (K : Section_Id) return String is
     (Ada.Strings.Fixed.Trim (K'Image, Ada.Strings.Both) & ": "
      & Km (From (K)) & " - " & Km (Upto (K)) & " km");

   function Load (File : String) return Bests is
      use Ada.Text_IO;
      F : File_Type;
      B : Bests := (others => 0.0);
   begin
      if not Ada.Directories.Exists (File) then
         return B;
      end if;
      Open (F, In_File, File);
      for K in Section_Id loop
         exit when End_Of_File (F);
         B (K) := Float'Max (0.0, Float'Value (Get_Line (F)));
      end loop;
      Close (F);
      return B;
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         return (others => 0.0);
   end Load;

   procedure Save (File : String; B : Bests) is
      use Ada.Text_IO;
      F : File_Type;
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (File));
      Create (F, Out_File, File);
      for T of B loop
         Put_Line (F, T'Image);
      end loop;
      Close (F);
   exception
      when others =>
         Put_Line ("Section times not saved");
   end Save;

end Sections;
